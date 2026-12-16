use std::{fs, path::PathBuf};

use fastcmd_infra::media::{local_video_paths, parse_ffprobe_metadata};
use fastcmd_infra::runtime::runtime_environment::strip_verbatim_prefix;
use tempfile::tempdir;

#[test]
fn probes_video_stream_with_fractional_rate_display_matrix_and_audio(
) -> Result<(), Box<dyn std::error::Error>> {
    let json = r#"{
        "streams": [
          {"index":0, "codec_name":"aac", "codec_type":"audio", "sample_rate":"48000"},
          {"index":1, "codec_name":"mjpeg", "codec_type":"video", "width":240, "height":240,
           "disposition":{"attached_pic":1}},
          {"index":2, "codec_name":"h264", "codec_type":"video", "width":1920, "height":1080,
           "avg_frame_rate":"30000/1001", "r_frame_rate":"30/1", "duration":"12.012000",
           "disposition":{"attached_pic":0}, "side_data_list":[
             {"side_data_type":"Display Matrix", "rotation":-90}]}
        ],
        "format":{"format_name":"mov,mp4,m4a,3gp,3g2,mj2", "duration":"12.033000"}
    }"#;
    let meta = parse_ffprobe_metadata(json)?;
    assert_eq!((meta.width, meta.height), (1080, 1920));
    assert_eq!(meta.codec_name, "h264");
    assert_eq!(meta.preview_color_filter, "");
    assert!(meta.has_audio);
    assert!((meta.duration_secs - 12.012).abs() < 1e-6);
    assert!((meta.fps - 30000.0 / 1001.0).abs() < 1e-9);
    Ok(())
}

#[test]
fn ycgco_correction_is_limited_to_matching_scrcpy_streams() -> Result<(), Box<dyn std::error::Error>>
{
    let mut probe = serde_json::json!({
        "streams": [{"codec_type":"video", "codec_name":"h264", "width":3200, "height":2000,
                     "color_space":"ycgco", "color_transfer":"smpte170m", "duration":"46.818"}],
        "format":{"tags":{"comment":"Recorded by scrcpy 4.0"}}
    });
    let filter = |json: &serde_json::Value| {
        parse_ffprobe_metadata(&json.to_string()).map(|meta| meta.preview_color_filter)
    };
    assert_eq!(filter(&probe)?, "setparams=colorspace=smpte170m");
    probe["streams"][0]["color_primaries"] = "bt709".into();
    assert_eq!(filter(&probe)?, "zscale=matrixin=ycgco:matrix=bt709");
    probe["streams"][0]["color_primaries"] = "unknown".into();
    probe["format"]["tags"]["comment"] = "other recording".into();
    assert_eq!(filter(&probe)?, "zscale=matrixin=ycgco:matrix=bt709");
    probe["streams"][0]["color_space"] = "bt709".into();
    assert_eq!(filter(&probe)?, "");
    Ok(())
}

#[test]
fn falls_back_to_container_duration_nominal_rate_and_legacy_rotation_tags(
) -> Result<(), Box<dyn std::error::Error>> {
    let json = r#"{
        "streams": [{"codec_type":"video", "codec_name":"vp9", "width":320, "height":180,
                     "tags":{"rotate":"90"}, "avg_frame_rate":"0/0", "r_frame_rate":"24/1",
                     "duration":"N/A"}], "format":{"duration":"3.5"}
    }"#;
    let meta = parse_ffprobe_metadata(json)?;
    assert_eq!((meta.width, meta.height), (180, 320));
    assert_eq!((meta.duration_secs, meta.fps), (3.5, 24.0));
    assert!(!meta.has_audio);
    let rotated =
        parse_ffprobe_metadata(&json.replace("\"90\"", "\"180\"").replace("24/1", "1/0"))?;
    assert_eq!(
        (rotated.width, rotated.height, rotated.fps),
        (320, 180, 30.0)
    );
    Ok(())
}

#[test]
fn rejects_invalid_metadata_and_audio_only_inputs() {
    for json in [
        "[",
        r#"{"streams":[{"codec_type":"audio"}]}"#,
        r#"{"streams":[{"codec_type":"video","width":0,"height":240,"duration":"1"}]}"#,
        r#"{"streams":[{"codec_type":"video","width":320,"height":240,"duration":"NaN"}]}"#,
    ] {
        assert!(parse_ffprobe_metadata(json).is_err(), "{json}");
    }
}

#[test]
fn filters_existing_local_videos_in_first_seen_order() -> Result<(), Box<dyn std::error::Error>> {
    let dir = tempdir()?;
    let candidates: Vec<PathBuf> = [
        "a.MP4", "b.mov", "c.MkV", "d.webm", "e.AVI", "f.m4v", "g.ts",
    ]
    .iter()
    .map(|name| dir.path().join(name))
    .collect();
    for p in &candidates {
        fs::write(p, [])?;
    }
    let expected = candidates
        .iter()
        .map(|p| fs::canonicalize(p).map(strip_verbatim_prefix))
        .collect::<Result<Vec<_>, _>>()?;
    let mut mixed = candidates;
    mixed.extend(
        [
            "a.MP4",
            "clip.mp4.txt",
            "missing.mp4",
            "folder.avi",
            "h.mts",
        ]
        .iter()
        .map(|name| dir.path().join(name)),
    );
    fs::write(dir.path().join("clip.mp4.txt"), [])?;
    fs::write(dir.path().join("h.mts"), [])?;
    fs::create_dir(dir.path().join("folder.avi"))?;
    assert_eq!(local_video_paths(&mixed), expected);
    Ok(())
}

#[tokio::test]
#[ignore = "requires ffmpeg (libx264) and ffprobe on PATH"]
async fn ffmpeg_round_trip() -> Result<(), Box<dyn std::error::Error>> {
    use fastcmd_infra::{media::VideoEngine, runtime::background_process::BackgroundProcess};
    use fastcmd_platform::create_platform_integration;

    let dir = tempdir()?;
    let source = dir.path().join("source video.mp4");
    let proxy = dir.path().join("scrub proxy.mp4");
    let output = tokio::process::Command::new("ffmpeg")
        .args([
            "-nostdin",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            "color=c=blue:s=64x48:r=4:d=1",
            "-c:v",
            "libx264",
        ])
        .arg(&source)
        .output()
        .await?;
    assert!(
        output.status.success(),
        "{}",
        String::from_utf8_lossy(&output.stderr)
    );
    let engine = VideoEngine::new(
        std::sync::Arc::new(fastcmd_infra::media::MediaRuntimeResolver::development(
            fastcmd_domain::AppPaths::new(dir.path().join("data")),
            &std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources"),
        )),
        BackgroundProcess::new(create_platform_integration().process_terminator()),
    );
    let metadata = engine.probe_metadata(&source).await?;
    assert_eq!(
        (metadata.width, metadata.height, metadata.fps),
        (64, 48, 4.0)
    );
    let full = engine.extract_frame(&source, 0.0, None).await?;
    assert_eq!(&full[..8], b"\x89PNG\r\n\x1a\n");
    assert_eq!(&full[16..24], &[0, 0, 0, 64, 0, 0, 0, 48]);
    let strip = engine
        .generate_filmstrip(&source, &[0.5, 0.0, 0.5], 12)
        .await?;
    assert_eq!(
        strip.iter().map(|(time, _)| *time).collect::<Vec<_>>(),
        [0.5, 0.0, 0.5]
    );
    for (_, image) in strip {
        assert_eq!(&image[16..24], &[0, 0, 0, 16, 0, 0, 0, 12]);
    }
    engine.build_scrub_proxy(&source, &proxy, 25).await?;
    let metadata = engine.probe_metadata(&proxy).await?;
    assert_eq!(
        (metadata.width, metadata.height, metadata.fps),
        (32, 24, 4.0)
    );
    assert!(!metadata.has_audio);
    assert!(engine.extract_frame(&source, 10.0, None).await.is_err());
    let complete_proxy = fs::read(&proxy)?;
    let invalid = dir.path().join("broken.mp4");
    fs::write(&invalid, b"invalid")?;
    assert!(engine
        .build_scrub_proxy(&invalid, &proxy, 10)
        .await
        .is_err());
    assert_eq!(fs::read(&proxy)?, complete_proxy);
    assert!(engine
        .build_scrub_proxy(&source, &source, 24)
        .await
        .is_err());
    Ok(())
}

fn frame(timestamp_secs: f64, size: usize) -> fastcmd_infra::media::CachedFrame {
    fastcmd_infra::media::CachedFrame {
        width: 2,
        height: 2,
        timestamp_secs,
        bytes: vec![0; size],
    }
}

#[test]
fn cache_evicts_by_payload_bytes_and_refreshes_reads() {
    use fastcmd_infra::media::VideoFrameCache;

    let cache = VideoFrameCache::with_budget(10);
    let a = cache.put(frame(0.0, 3));
    let b = cache.put(frame(1.0, 2));
    let c = cache.put(frame(2.0, 5));
    assert_eq!(cache.total_bytes(), 10);
    assert_eq!(cache.get(&a).as_deref(), Some(&frame(0.0, 3)));
    let d = cache.put(frame(3.0, 6));
    assert!(cache.get(&b).is_none());
    assert!(cache.get(&c).is_none());
    assert!(cache.get(&a).is_some());
    assert!(cache.get(&d).is_some());
    assert_eq!((cache.len(), cache.total_bytes()), (2, 9));
}

#[test]
fn cache_keeps_the_newest_oversize_frame_even_with_a_zero_budget() {
    use fastcmd_infra::media::VideoFrameCache;

    for budget in [0, 4] {
        let cache = VideoFrameCache::with_budget(budget);
        let old = cache.put(frame(0.0, 8));
        let newest = cache.put(frame(1.0, 12));
        assert_eq!((cache.len(), cache.total_bytes()), (1, 12));
        assert!(cache.get(&old).is_none());
        assert_eq!(cache.get(&newest).as_deref(), Some(&frame(1.0, 12)));
    }
}

#[test]
fn live_updates_replace_one_slot_and_clear_releases_both_kinds_of_frame() {
    use fastcmd_infra::media::VideoFrameCache;

    let cache = VideoFrameCache::with_budget(4);
    let still = cache.put(frame(0.0, 4));
    let old_live = cache.put_live(frame(1.0, 10));
    let new_live = cache.put_live(frame(2.0, 20));
    assert_ne!(old_live, new_live);
    for key in [&old_live, &new_live] {
        assert_eq!(cache.get(key).as_deref(), Some(&frame(2.0, 20)));
    }
    assert_eq!((cache.len(), cache.total_bytes()), (1, 4));
    assert!(cache.get(&still).is_some());

    cache.clear();
    assert!(cache.is_empty());
    assert_eq!(cache.total_bytes(), 0);
    assert!(cache.get(&new_live).is_none());
    let fresh = cache.put(frame(3.0, 1));
    assert_ne!(fresh, still);
    assert!(cache.get(&still).is_none());
}
