use poptools_infra::runtime::python_doctor::PythonDoctor;
use std::fs;

#[test]
fn finds_external_imports_in_source_without_executing_it() -> Result<(), Box<dyn std::error::Error>>
{
    let dir = tempfile::tempdir()?;
    fs::write(dir.path().join("sibling.py"), "")?;
    fs::create_dir(dir.path().join("local_pkg"))?;
    let source = r#"
import os, tomllib, sibling
from .relative import Fake
from local_pkg.module import Thing
"""An example:
import ignored
"""
if condition: import cv2 as cv, PIL.Image
try:
    from yaml import (
        safe_load,
        dump,
    )
except ImportError: pass
import requests, \
    bs4  # import ignored
print("from fake import fake"); raise RuntimeError()
"#;
    let script = dir.path().join("script.py");
    fs::write(&script, source)?;
    let imports = PythonDoctor::inspect_file(&script)?;
    assert_eq!(imports, ["PIL", "bs4", "cv2", "requests", "yaml"]);
    let packages: Vec<_> = imports
        .iter()
        .map(|name| PythonDoctor::pip_package(name))
        .collect();
    assert_eq!(
        packages,
        [
            "Pillow",
            "beautifulsoup4",
            "opencv-python",
            "requests",
            "PyYAML"
        ]
    );
    Ok(())
}
