use std::{
    io::{self, Read, Write},
    path::Path,
    sync::{mpsc as control, Mutex},
    thread,
    time::Duration,
};

use portable_pty::{native_pty_system, Child, CommandBuilder, MasterPty, PtySize};
use tokio::sync::{mpsc, oneshot, watch};

use crate::InfraError;

type SessionStreams = (
    PortablePtySession,
    mpsc::Receiver<Vec<u8>>,
    watch::Receiver<Option<u32>>,
);
type Reply = control::Sender<io::Result<()>>;

enum Request {
    Resize(PtySize, Reply),
    Kill(Reply),
}

pub struct PortablePtySession {
    writer: Mutex<Box<dyn Write + Send>>,
    requests: control::Sender<Request>,
    stop_output: Mutex<Option<oneshot::Sender<()>>>,
}

impl PortablePtySession {
    pub fn spawn(
        program: &str,
        args: &[String],
        cwd: Option<&Path>,
        env: &[(String, String)],
        cols: u16,
        rows: u16,
    ) -> Result<SessionStreams, InfraError> {
        let pair = native_pty_system()
            .openpty(size(cols, rows))
            .map_err(io::Error::other)?;
        let reader = pair.master.try_clone_reader().map_err(io::Error::other)?;
        let writer = pair.master.take_writer().map_err(io::Error::other)?;
        let mut command = CommandBuilder::new(program);
        command.args(args);
        if let Some(cwd) = cwd.filter(|dir| dir.is_dir()) {
            command.cwd(cwd);
        }
        for (key, value) in env {
            command.env(key, value);
        }

        let (output, chunks) = mpsc::channel(64);
        let (stop_output, stop) = oneshot::channel();
        // The PTY reader blocks in the OS. Its own thread also drives cancellable
        // channel sends, so spawn can be called outside a Tokio runtime.
        let runtime = tokio::runtime::Builder::new_current_thread().build()?;
        thread::Builder::new()
            .name("pty-output".into())
            .spawn(move || {
                runtime.block_on(forward_output(reader, output, stop));
            })?;

        let (requests, commands) = control::channel();
        let (started, ready) = control::channel();
        let (status, exit) = watch::channel(None);
        thread::Builder::new()
            .name("pty-child".into())
            .spawn(move || {
                let child = pair.slave.spawn_command(command).map_err(io::Error::other);
                drop(pair.slave);
                match child {
                    Ok(mut child) => {
                        let _ = started.send(Ok(()));
                        let result = supervise(&mut *child, &*pair.master, commands);
                        // Release the console even when a caller holds a watch borrow.
                        drop(pair.master);
                        if let Ok(result) = result {
                            status.send_replace(Some(result.exit_code()));
                        }
                    }
                    Err(err) => {
                        let _ = started.send(Err(err));
                    }
                }
            })?;
        ready.recv().map_err(io::Error::other)??;
        Ok((
            Self {
                writer: Mutex::new(writer),
                requests,
                stop_output: Mutex::new(Some(stop_output)),
            },
            chunks,
            exit,
        ))
    }

    pub fn write(&self, data: &[u8]) -> Result<(), InfraError> {
        if data.is_empty() {
            return Ok(());
        }
        let mut writer = self.writer.lock().unwrap_or_else(|err| err.into_inner());
        writer.write_all(data)?;
        writer.flush()?;
        Ok(())
    }

    pub fn resize(&self, cols: u16, rows: u16) -> Result<(), InfraError> {
        let (reply, result) = control::channel();
        if self
            .requests
            .send(Request::Resize(size(cols, rows), reply))
            .is_err()
        {
            return Err(io::Error::new(io::ErrorKind::BrokenPipe, "PTY has exited").into());
        }
        result.recv().map_err(io::Error::other)??;
        Ok(())
    }

    /// Drain the output pipe independently of consumers before reaping the PTY.
    /// This also releases a child while concurrent writers still own a session handle.
    pub fn close(&self) -> Result<(), InfraError> {
        self.stop_output
            .lock()
            .unwrap_or_else(|err| err.into_inner())
            .take();
        self.kill()
    }

    pub fn kill(&self) -> Result<(), InfraError> {
        let (reply, result) = control::channel();
        if self.requests.send(Request::Kill(reply)).is_ok() {
            // The child may exit naturally before the supervisor handles the request.
            if let Ok(killed) = result.recv() {
                killed?;
            }
        }
        Ok(())
    }
}

impl Drop for PortablePtySession {
    fn drop(&mut self) {
        let _ = self.close();
    }
}

fn size(cols: u16, rows: u16) -> PtySize {
    PtySize {
        cols: cols.max(2),
        rows: rows.max(1),
        ..PtySize::default()
    }
}

// One owner both signals and reaps the child. In particular, a delayed kill
// cannot signal a Unix PID that the waiter already reaped and the OS reused.
fn supervise(
    child: &mut dyn Child,
    master: &dyn MasterPty,
    requests: control::Receiver<Request>,
) -> io::Result<portable_pty::ExitStatus> {
    loop {
        match child.try_wait() {
            Ok(Some(exit)) => break Ok(exit),
            Err(err) if err.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => {
                let _ = child.kill();
                break child.wait();
            }
            Ok(None) => {}
        }
        match requests.recv_timeout(Duration::from_millis(50)) {
            Ok(Request::Resize(size, reply)) => {
                let _ = reply.send(master.resize(size).map_err(io::Error::other));
            }
            Ok(Request::Kill(reply)) => {
                if let Err(err) = child.kill() {
                    let _ = reply.send(Err(err));
                    continue;
                }
                let exit = child.wait()?;
                let _ = reply.send(Ok(()));
                return Ok(exit);
            }
            Err(control::RecvTimeoutError::Disconnected) => {
                let _ = child.kill();
                break child.wait();
            }
            Err(control::RecvTimeoutError::Timeout) => {}
        }
    }
}

async fn forward_output(
    mut reader: Box<dyn Read + Send>,
    output: mpsc::Sender<Vec<u8>>,
    mut stop: oneshot::Receiver<()>,
) {
    let mut buffer = [0; 8192];
    loop {
        let len = match reader.read(&mut buffer) {
            Ok(0) => return,
            Ok(len) => len,
            Err(err) if err.kind() == io::ErrorKind::Interrupted => continue,
            Err(_) => return,
        };
        tokio::select! {
            _ = &mut stop => break,
            sent = output.send(buffer[..len].to_vec()) => {
                if sent.is_err() { break; }
            }
        }
    }
    // ConPTY can block in ClosePseudoConsole until its output pipe is drained,
    // including when the frontend has already stopped receiving chunks.
    drop(output);
    let _ = io::copy(&mut reader, &mut io::sink());
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::error::Error;

    fn test_shell() -> (&'static str, Vec<String>) {
        #[cfg(windows)]
        {
            (
                "cmd.exe",
                vec!["/Q".into(), "/K".into(), "echo POPTOOLS_PTY_READY".into()],
            )
        }
        #[cfg(not(windows))]
        {
            ("/bin/sh", vec!["-i".into()])
        }
    }

    #[tokio::test]
    async fn spawns_writes_reads_resizes_and_closes_real_pty() -> Result<(), Box<dyn Error>> {
        let (program, args) = test_shell();
        let (session, mut output, mut exit) =
            PortablePtySession::spawn(program, &args, None, &[], 0, 0)?;

        session.resize(96, 28)?;
        session.write(b"echo POPTOOLS_ECHO_42\r\nexit\r\n")?;

        let mut collected = String::new();
        let deadline = tokio::time::Instant::now() + Duration::from_secs(10);
        while tokio::time::Instant::now() < deadline {
            match tokio::time::timeout(Duration::from_millis(500), output.recv()).await {
                Ok(Some(chunk)) => {
                    collected.push_str(&String::from_utf8_lossy(&chunk));
                    if collected.contains("POPTOOLS_ECHO_42") {
                        break;
                    }
                }
                Ok(None) => break,
                Err(_) => {}
            }
        }
        assert!(
            collected.contains("POPTOOLS_ECHO_42"),
            "expected echoed token in PTY output, got: {collected:?}"
        );

        let _ = tokio::time::timeout(Duration::from_secs(5), exit.wait_for(Option::is_some)).await;
        session.close()?;
        Ok(())
    }

    #[tokio::test]
    async fn close_terminates_idle_shell_without_hanging() -> Result<(), Box<dyn Error>> {
        let (program, args) = test_shell();
        let (session, _output, _exit) =
            PortablePtySession::spawn(program, &args, None, &[], 80, 24)?;
        tokio::time::timeout(
            Duration::from_secs(5),
            tokio::task::spawn_blocking(move || session.close()),
        )
        .await???;
        Ok(())
    }
}
