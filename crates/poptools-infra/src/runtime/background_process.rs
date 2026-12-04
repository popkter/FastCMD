use std::{
    io,
    process::{ExitStatus, Stdio},
    sync::Arc,
    time::Duration,
};

use poptools_platform::ProcessTerminator;
use tokio::{
    io::{AsyncRead, AsyncReadExt},
    process::Command,
    time::timeout,
};

use crate::InfraError;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum OutputStream {
    Stdout,
    Stderr,
}

pub struct BackgroundProcess {
    terminator: Arc<dyn ProcessTerminator>,
}

impl BackgroundProcess {
    pub fn new(terminator: Arc<dyn ProcessTerminator>) -> Self {
        Self { terminator }
    }

    /// Deliver raw chunks as they arrive. A UTF-8 code point can span two chunks.
    pub async fn run(
        &self,
        command: &mut Command,
        time_limit: Duration,
        on_output: impl Fn(OutputStream, &[u8]) + Send + Sync,
    ) -> Result<ExitStatus, InfraError> {
        self.spawn(command)?
            .wait_until(time_limit, on_output, std::future::pending())
            .await
    }

    pub fn spawn(&self, command: &mut Command) -> Result<RunningProcess, InfraError> {
        command
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        #[cfg(windows)]
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
        #[cfg(unix)]
        command.process_group(0);
        Ok(RunningProcess {
            child: command.spawn()?,
            terminator: self.terminator.clone(),
        })
    }
}

pub struct RunningProcess {
    child: tokio::process::Child,
    terminator: Arc<dyn ProcessTerminator>,
}

impl RunningProcess {
    pub fn id(&self) -> Option<u32> {
        self.child.id()
    }

    /// Both timeout and cancellation terminate descendants before reaping the root.
    pub async fn wait_until(
        self,
        time_limit: Duration,
        on_output: impl Fn(OutputStream, &[u8]) + Send + Sync,
        cancelled: impl std::future::Future<Output = ()> + Send,
    ) -> Result<ExitStatus, InfraError> {
        let mut child = self.child;
        let stdout = child
            .stdout
            .take()
            .ok_or_else(|| io::Error::other("stdout pipe unavailable"))?;
        let stderr = child
            .stderr
            .take()
            .ok_or_else(|| io::Error::other("stderr pipe unavailable"))?;

        let completion = timeout(time_limit, async {
            // Keep the root's process handle/PID until both pipes close. A descendant
            // may inherit either pipe and keep it open after the root has exited.
            tokio::try_join!(
                drain(stdout, OutputStream::Stdout, &on_output),
                drain(stderr, OutputStream::Stderr, &on_output)
            )?;
            child.wait().await
        });
        let error = tokio::select! {
            _ = cancelled => InfraError::Io(io::Error::new(io::ErrorKind::Interrupted, "process stopped")),
            result = completion => match result {
                Ok(Ok(status)) => return Ok(status),
                Ok(Err(error)) => InfraError::from(error),
                Err(_) => InfraError::Timeout,
            }
        };

        if let Some(pid) = child.id() {
            let terminator = Arc::clone(&self.terminator);
            // Always reap the direct child, including when a platform adapter fails.
            let tree_result =
                tokio::task::spawn_blocking(move || terminator.terminate_tree(pid)).await;
            let _ = child.start_kill();
            child.wait().await?;
            tree_result.map_err(io::Error::other)??;
        }
        Err(error)
    }
}

async fn drain(
    mut pipe: impl AsyncRead + Unpin,
    stream: OutputStream,
    on_output: &(impl Fn(OutputStream, &[u8]) + Sync),
) -> io::Result<()> {
    let mut buffer = [0; 8192];
    loop {
        let n = pipe.read(&mut buffer).await?;
        if n == 0 {
            return Ok(());
        }
        on_output(stream, &buffer[..n]);
    }
}
