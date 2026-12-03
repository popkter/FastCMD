use std::{fs, path::Path};

use poptools_domain::{AppPaths, ThemeCatalogPort};
use poptools_infra::desktop::theme_catalog::ThemeCatalog;
use serde_json::{json, Value};

#[test]
fn user_overrides_must_pass_the_same_validation_as_bundled_themes(
) -> Result<(), Box<dyn std::error::Error>> {
    let workspace = tempfile::tempdir()?;
    let paths = AppPaths::new(workspace.path());
    let bundled = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../resources/themes");
    let catalog = ThemeCatalog::load(&bundled, &paths)?;
    assert_eq!(catalog.list_themes()?.len(), 4);
    assert_eq!(catalog.list_themes()?[0].id, "material3");
    let mut custom: Value = serde_json::from_slice(&fs::read(bundled.join("mario.json"))?)?;
    fs::create_dir_all(paths.themes_dir())?;
    custom["name"] = json!("Custom Mario");
    fs::write(
        paths.themes_dir().join("mario.json"),
        serde_json::to_vec(&custom)?,
    )?;
    custom["radius"]["small"] = json!(-2);
    fs::write(
        paths.themes_dir().join("bad.json"),
        serde_json::to_vec(&custom)?,
    )?;
    custom["radius"]["small"] = json!(8);
    custom["darkColors"]["primaryHover"] = json!("orange");
    fs::write(
        paths.themes_dir().join("glass.json"),
        serde_json::to_vec(&custom)?,
    )?;

    let catalog = ThemeCatalog::load(&bundled, &paths)?;
    assert_eq!(catalog.resolve("bad"), "material3");
    assert_eq!(catalog.resolve("../mario"), "material3");
    assert_eq!(
        catalog.theme_config("mario")?.ok_or("missing mario")?["name"],
        "Custom Mario"
    );
    let bundled_glass: Value = serde_json::from_slice(&fs::read(bundled.join("glass.json"))?)?;
    assert_eq!(catalog.theme_config("glass")?, Some(bundled_glass));
    assert_eq!(catalog.theme_config("bad")?, None);
    Ok(())
}
