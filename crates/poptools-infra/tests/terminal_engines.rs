use std::path::PathBuf;

use poptools_infra::terminal::Osc7Parser;

#[test]
fn osc7_decodes_windows_and_unix_directories_with_optional_hosts() {
    for (uri, expected) in [
        ("file:///C:/Users/Me", "C:/Users/Me"),
        ("file://localhost/D:/A%20B", "D:/A B"),
        ("file://WORKSTATION/c:/", "c:/"),
        ("file:///", "/"),
        ("file:///Users/a+b", "/Users/a+b"),
        ("file://HOST/Users/%E9%9B%AA%25", "/Users/雪%"),
    ] {
        for terminator in ["\x07", "\x1b\\"] {
            let sequence = format!("\x1b]7;{uri}{terminator}");
            assert_eq!(
                Osc7Parser::new().feed(sequence.as_bytes()),
                Some(PathBuf::from(expected)),
                "{sequence:?}"
            );
        }
    }
}

#[test]
fn osc7_handles_bytewise_input_and_every_split_including_the_terminator() {
    let sequence = "prompt>\x1b]7;file://HOST/文/%E2%98%80%20x\x1b\\";
    let expected = PathBuf::from("/文/☀ x");
    let bytes = sequence.as_bytes();

    for split in 0..bytes.len() {
        let mut parser = Osc7Parser::new();
        assert_eq!(parser.feed(&bytes[..split]), None, "split {split}");
        assert_eq!(parser.feed(&bytes[split..]), Some(expected.clone()));
    }
    let mut parser = Osc7Parser::new();
    let paths: Vec<_> = bytes
        .chunks(1)
        .filter_map(|byte| parser.feed(byte))
        .collect();
    assert_eq!(paths, [expected]);
}

#[test]
fn osc7_returns_the_latest_valid_directory_and_keeps_an_unfinished_successor() {
    let mut parser = Osc7Parser::new();
    let chunk = b"\x1b]7;file:///first\x07\x1b]7;file:///last\x1b\\\x1b]7;file:///%ff\x07\x1b]7;fi";
    assert_eq!(parser.feed(chunk), Some(PathBuf::from("/last")));
    assert_eq!(parser.feed(b"le:///next\x07"), Some(PathBuf::from("/next")));
    assert_eq!(parser.feed(b""), None);
}

#[test]
fn osc7_ignores_malformed_sequences_and_resynchronizes_at_a_new_escape() {
    let mut parser = Osc7Parser::new();
    for invalid in [
        &b"\x1b]0;file:///wrong-command\x07"[..],
        b"\x1b]7;https://HOST/wrong-scheme\x07",
        b"\x1b]7;file://only-a-host\x07",
        b"\x1b]7;file:///%\x07",
        b"\x1b]7;file:///%2x\x07",
        b"\x1b]7;file:///%00\x07",
        b"\x1b]7;file:///\xff\x07",
        b"\x1b]7;file:///broken\x1bX\x07",
    ] {
        assert_eq!(parser.feed(invalid), None, "{invalid:?}");
    }

    assert_eq!(
        parser.feed(b"\x1b]7;file:///unfinished\x1b]7;file:///recovered\x07"),
        Some(PathBuf::from("/recovered"))
    );
}

#[test]
fn osc7_discards_overlong_notifications_and_accepts_subsequent_ones() {
    let mut parser = Osc7Parser::new();
    assert_eq!(parser.feed(b"\x1b]7;file:///"), None);
    assert_eq!(parser.feed(&[b'x'; 9000]), None);
    assert_eq!(parser.feed(b"tail\x1b\\"), None);
    assert_eq!(parser.feed(b"\x1b]7;file:///ok\x07"), Some("/ok".into()));
}

#[tokio::test]
async fn pty_streams_shell_output_and_reports_clean_exit() -> Result<(), Box<dyn std::error::Error>>
{
    use std::time::Duration;

    use poptools_infra::terminal::PortablePtySession;

    #[cfg(windows)]
    let (program, args) = (
        "cmd",
        vec!["/C".into(), "echo".into(), "poptools-pty-ok".into()],
    );
    #[cfg(unix)]
    let (program, args) = ("/bin/sh", vec!["-c".into(), "echo poptools-pty-ok".into()]);
    let (_session, mut output, mut exit) =
        PortablePtySession::spawn(program, &args, None, &[], 80, 24)?;
    tokio::time::timeout(Duration::from_secs(10), async {
        let mut bytes = Vec::new();
        while let Some(chunk) = output.recv().await {
            bytes.extend(chunk);
        }
        assert!(
            String::from_utf8_lossy(&bytes).contains("poptools-pty-ok"),
            "{bytes:?}"
        );
        assert_eq!(*exit.wait_for(Option::is_some).await?, Some(0));
        Ok::<_, tokio::sync::watch::error::RecvError>(())
    })
    .await??;
    Ok(())
}
