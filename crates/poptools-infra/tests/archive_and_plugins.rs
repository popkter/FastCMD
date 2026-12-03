mod archive {
    use std::{
        error::Error,
        fs::{self, File},
        io::Write,
        path::Path,
    };

    use flate2::{write::GzEncoder, Compression};
    use poptools_domain::HashAlgorithm;
    use poptools_infra::runtime::archive_installer::ArchiveInstaller;
    use zip::{write::SimpleFileOptions, ZipWriter};

    #[test]
    fn verifies_sha256_and_sha512_without_trusting_the_filename() -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let file = temp.path().join("data");
        fs::write(&file, b"abc")?;
        for (algorithm, expected) in [
        (HashAlgorithm::Sha256,"ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
        (HashAlgorithm::Sha512,"ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
    ] {
        ArchiveInstaller::verify(&file, algorithm, &expected.to_ascii_uppercase())?;
        assert!(ArchiveInstaller::verify(&file, algorithm, &"0".repeat(expected.len())).is_err());
        assert!(ArchiveInstaller::verify(&file, algorithm, "wrong length").is_err());
    }
        Ok(())
    }

    fn zip_fixture(path: &Path, name: &str, link: bool) -> Result<(), Box<dyn Error>> {
        let mut zip = ZipWriter::new(File::create(path)?);
        zip.start_file("bin/valid", SimpleFileOptions::default())?;
        zip.write_all(b"payload")?;
        if link {
            zip.add_symlink("alias", name, SimpleFileOptions::default())?;
        } else {
            zip.start_file(name, SimpleFileOptions::default())?;
            zip.write_all(b"fixture")?;
        }
        zip.finish()?;
        Ok(())
    }

    #[test]
    fn rejects_zip_slip_and_escaping_links_without_publishing_partial_files(
    ) -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let package = temp.path().join("test.zip");
        let dest = temp.path().join("runtime");
        fs::create_dir(&dest)?;
        for (name, link) in [
            ("../outside", false),
            (r"bin\..\outside", false),
            ("/absolute", false),
            ("C:relative", false),
            (r"C:\absolute", false),
            (r"\\host\share", false),
            ("../outside", true),
        ] {
            zip_fixture(&package, name, link)?;
            assert!(
                ArchiveInstaller::extract(&package, &dest).is_err(),
                "{name}"
            );
            assert_eq!(fs::read_dir(&dest)?.count(), 0);
        }
        assert!(!temp.path().join("outside").exists());
        zip_fixture(&package, "nested/file", false)?;
        ArchiveInstaller::extract(&package, &dest)?;
        assert_eq!(fs::read(dest.join("nested/file"))?, b"fixture");
        Ok(())
    }

    #[test]
    fn reads_compressed_tar_and_rejects_external_tar_links() -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let package = temp.path().join("test.tar.gz");
        for external_link in [false, true] {
            let dest = temp
                .path()
                .join(if external_link { "invalid" } else { "valid" });
            let enc = GzEncoder::new(File::create(&package)?, Compression::fast());
            let mut tar = tar::Builder::new(enc);
            let mut header = tar::Header::new_gnu();
            header.set_size(3);
            header.set_mode(0o755);
            tar.append_data(&mut header, "bin/app", &b"abc"[..])?;
            if external_link {
                let mut link = tar::Header::new_gnu();
                link.set_entry_type(tar::EntryType::Symlink);
                link.set_size(0);
                link.set_mode(0o777);
                tar.append_link(&mut link, "bin/link", "../../escape")?;
            }
            tar.into_inner()?.finish()?;
            if external_link {
                assert!(ArchiveInstaller::extract(&package, &dest).is_err());
                assert!(!dest.exists());
            } else {
                ArchiveInstaller::extract(&package, &dest)?;
                assert_eq!(fs::read(dest.join("bin/app"))?, b"abc");
                #[cfg(unix)]
                {
                    use std::os::unix::fs::PermissionsExt;
                    assert_ne!(
                        fs::metadata(dest.join("bin/app"))?.permissions().mode() & 0o111,
                        0
                    );
                }
            }
        }
        Ok(())
    }

    #[test]
    fn tar_entries_use_the_same_portable_path_checks_as_zip() -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let file = temp.path().join("package.tar");
        let mut builder = tar::Builder::new(File::create(&file)?);
        let mut header = tar::Header::new_ustar();
        // Set the raw name so the writer's own path checks do not preempt the reader test.
        header.as_mut_bytes()[..9].copy_from_slice(b"../escape");
        header.set_size(3);
        header.set_mode(0o644);
        header.set_cksum();
        builder.append(&header, &b"abc"[..])?;
        builder.into_inner()?;
        let destination = temp.path().join("runtime");
        assert!(ArchiveInstaller::extract(&file, &destination).is_err());
        assert!(!destination.exists());
        assert!(!temp.path().join("escape").exists());
        Ok(())
    }

    #[cfg(unix)]
    #[test]
    fn relative_symlink_still_resolves_after_the_archive_is_published() -> Result<(), Box<dyn Error>>
    {
        let temp = tempfile::tempdir()?;
        let file = temp.path().join("package.zip");
        let mut zip = ZipWriter::new(File::create(&file)?);
        zip.add_symlink("bin/tool", "../lib/tool", SimpleFileOptions::default())?;
        zip.start_file(
            "lib/tool",
            SimpleFileOptions::default().unix_permissions(0o755),
        )?;
        zip.write_all(b"tool")?;
        zip.finish()?;
        let dest = temp.path().join("runtime");
        ArchiveInstaller::extract(&file, &dest)?;
        assert_eq!(fs::read(dest.join("bin/tool"))?, b"tool");
        Ok(())
    }
}

mod plugins {
    use std::{
        env,
        error::Error,
        fs::{self, File},
        io::Write,
        path::Path,
        process::Command,
    };

    use poptools_domain::{
        AppPaths, HashAlgorithm, PluginInstallRecord, PluginKind, PluginPackage,
    };
    use poptools_infra::{
        runtime::{
            plugin_service::PluginService,
            runtime_environment::{Executable, RuntimeEnvironment},
        },
        InfraError,
    };
    use poptools_platform::create_platform_integration;
    use sha2::{Digest, Sha256};
    use zip::{write::SimpleFileOptions, ZipWriter};

    const POWERSHELL: PluginKind = PluginKind::Powershell;
    fn pwsh() -> &'static str {
        if cfg!(windows) {
            "pwsh.exe"
        } else {
            "pwsh"
        }
    }

    fn fixture(archive: &Path) -> Result<PluginPackage, Box<dyn Error>> {
        let mut zip = ZipWriter::new(File::create(archive)?);
        zip.start_file(
            format!("bundle/{}", pwsh()),
            SimpleFileOptions::default().unix_permissions(0o755),
        )?;
        zip.write_all(b"fixture executable")?;
        zip.finish()?;
        Ok(PluginPackage {
            version: "7.6.6".into(),
            url: "https://example.invalid/pwsh.zip".into(),
            algorithm: HashAlgorithm::Sha256,
            digest: hex::encode(Sha256::digest(fs::read(archive)?)),
            inner: "bundle".into(),
        })
    }

    #[test]
    fn installs_rolls_back_a_bad_update_and_persists_uninstall_across_restarts(
    ) -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let archive = temp.path().join("package.zip");
        let package = fixture(&archive)?;
        let service = PluginService::new(paths.clone());
        let record = service.install(POWERSHELL, &package, &archive)?;
        let root = paths.plugins_dir().join("powershell");
        let persisted: PluginInstallRecord =
            serde_json::from_slice(&fs::read(root.join("installed.json"))?)?;
        assert_eq!(record, persisted);
        let restarted = PluginService::new(paths.clone());
        let exe = restarted.executable(POWERSHELL)?;
        assert_eq!(fs::read(&exe)?, b"fixture executable");
        let runtime = RuntimeEnvironment::new(
            paths.clone(),
            create_platform_integration().process_terminator(),
        );
        assert_eq!(
            runtime.resolve(Executable::Powershell, &Default::default())?,
            exe
        );
        let stale = root.join(".install-abandoned");
        fs::create_dir(&stale)?;
        let unrelated = root.join("notes");
        fs::create_dir(&unrelated)?;
        restarted.recover()?;
        assert!(!stale.exists() && unrelated.exists());
        fs::write(&archive, b"corrupted")?;
        assert!(restarted.install(POWERSHELL, &package, &archive).is_err());
        assert_eq!(restarted.record(POWERSHELL)?, Some(record));
        assert!(exe.is_file());
        restarted.uninstall(POWERSHELL)?;
        assert!(!exe.exists());
        assert!(unrelated.exists());
        assert!(root.join(".operation.lock").is_file());
        fs::create_dir_all(root.join("seed/runtime"))?;
        assert!(!service.seed(POWERSHELL)?);
        assert!(!service.migrate(POWERSHELL, &package, temp.path())?);
        service.recover()?;
        assert_eq!(
            service.record(POWERSHELL)?,
            Some(PluginInstallRecord {
                removed: true,
                ..Default::default()
            })
        );
        Ok(())
    }

    #[test]
    fn seeds_and_migrates_existing_runtimes_without_changing_the_source(
    ) -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path().join("data"));
        let package = fixture(&temp.path().join("package"))?;
        let service = PluginService::new(paths.clone());
        let seed = paths.plugins_dir().join("powershell/seed");
        fs::create_dir_all(seed.join("runtime"))?;
        fs::write(seed.join("package.json"), serde_json::to_vec(&package)?)?;
        assert!(service.seed(POWERSHELL).is_err());
        assert!(seed.join("package.json").exists());
        fs::write(seed.join("runtime").join(pwsh()), b"seed")?;
        assert!(service.seed(POWERSHELL)?);
        assert_eq!(fs::read(service.executable(POWERSHELL)?)?, b"seed");
        assert!(!seed.exists());
        let legacy = temp.path().join("legacy");
        let python = if cfg!(windows) {
            "python.exe"
        } else {
            "bin/python3"
        };
        fs::create_dir_all(legacy.join("bin"))?;
        fs::write(legacy.join(python), b"legacy")?;
        assert!(service.migrate(PluginKind::Python, &package, &legacy)?);
        assert!(!service.migrate(PluginKind::Python, &package, &legacy)?);
        assert_eq!(
            fs::read(service.executable(PluginKind::Python)?)?,
            b"legacy"
        );
        assert!(legacy.join(python).exists());
        Ok(())
    }

    const LOCK_TEST_DATA: &str = "POPTOOLS_PLUGIN_LOCK_FIXTURE";

    #[test]
    fn independent_process_attempts_mutation() -> Result<(), Box<dyn Error>> {
        if let Some(dir) = env::var_os(LOCK_TEST_DATA) {
            let service = PluginService::new(AppPaths::new(dir));
            assert!(matches!(
                service.uninstall(POWERSHELL),
                Err(InfraError::Busy(_))
            ));
        }
        Ok(())
    }

    #[test]
    fn an_os_lock_blocks_a_second_process_and_is_reusable_after_release(
    ) -> Result<(), Box<dyn Error>> {
        let temp = tempfile::tempdir()?;
        let paths = AppPaths::new(temp.path());
        let root = paths.plugins_dir().join("powershell");
        fs::create_dir_all(&root)?;
        let lock = File::options()
            .read(true)
            .write(true)
            .create_new(true)
            .open(root.join(".operation.lock"))?;
        fs2::FileExt::lock_exclusive(&lock)?;
        let status = Command::new(env::current_exe()?)
            .args(["--exact", "plugins::independent_process_attempts_mutation"])
            .env(LOCK_TEST_DATA, temp.path())
            .status()?;
        assert!(status.success());
        assert!(!root.join("installed.json").exists());
        drop(lock);
        PluginService::new(paths).uninstall(POWERSHELL)?;
        Ok(())
    }
}
