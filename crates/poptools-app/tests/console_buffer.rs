use poptools_app::{ConsoleLine, ConsoleRingBuffer};
#[test]
fn deltas_can_reconstruct_each_snapshot_across_evictions() {
    let ring = ConsoleRingBuffer::new(3);
    let first = ring.append_chunk("A", "stdout", "one\ntwo\n");
    assert_eq!(first.len(), 2);
    assert_eq!(first[0].tool_id, "A");
    assert_eq!(first[1].tool_id, "");
    assert_eq!(first[0].appended, first[1].appended);
    let mut displayed = first[1].appended.clone();
    for (id, text) in [
        ("B", "three\n"),
        ("A", "four\nfive\n"),
        ("B", "6\n7\n8\n9\n10\n"),
    ] {
        let delta = ring.append_chunk(id, "stderr", text);
        let global = &delta[1];
        assert!(!global.reset);
        assert!(global.appended.len() <= text.lines().count());
        displayed.drain(..global.trimmed_count);
        displayed.extend_from_slice(&global.appended);
        assert_eq!(displayed, ring.snapshot(""));
    }
    assert_eq!(
        ring.snapshot("A")
            .iter()
            .map(|l| l.text.as_str())
            .collect::<Vec<_>>(),
        ["two", "four", "five"]
    );
    assert_eq!(ring.snapshot("B").len(), 3);
    assert!(displayed.windows(2).all(|w| w[1].seq > w[0].seq));
    let clear = ring.clear("A");
    assert!(clear.reset && clear.appended.is_empty());
    assert!(ring.snapshot("A").is_empty());
    assert_eq!(ring.snapshot(""), displayed);
    let delta = ring.append_chunk("", "system", "global only\n");
    assert_eq!(delta.len(), 1);
}
#[test]
fn fragmented_lines_are_stream_local_and_only_new_lines_are_sent() {
    let ring = ConsoleRingBuffer::default();
    assert!(ring.append_chunk("A", "stdout", "part").is_empty());
    assert!(ring.append_chunk("A", "stderr", "error").is_empty());
    let d = ring.append_chunk("A", "stdout", "ial\r\n");
    assert_eq!(d[0].appended[0].text, "partial");
    assert_eq!(ring.flush("A", "stderr")[0].appended[0].text, "error");
    for _ in 0..20 {
        ring.append_chunk("A", "stdout", &format!("{}\n", "a".repeat(12_000)));
    }
    let delta = ring.append_chunk("A", "stdout", "new\n");
    assert!(matches!(&delta[0].appended[..],[ConsoleLine{text,..}] if text=="new"));
    assert_eq!(delta[0].trimmed_count, 0);
    ring.append_chunk("A", "stdout", "unfinished");
    ring.clear("A");
    assert!(ring.flush("A", "stdout").is_empty());
}

#[test]
fn an_exactly_full_line_followed_by_split_crlf_has_no_phantom_line() {
    let ring = ConsoleRingBuffer::new(2);
    let text = "x".repeat(16 * 1024);
    assert!(ring.append_chunk("A", "stdout", &text).is_empty());
    assert!(ring.append_chunk("A", "stdout", "\r").is_empty());
    let deltas = ring.append_chunk("A", "stdout", "\n");
    assert_eq!(deltas[0].appended.len(), 1);
    assert_eq!(deltas[0].appended[0].text, text);
}
