use fastcmd_domain::*;
use serde_json::json;
use std::collections::BTreeMap;

#[test]
fn normalize_and_reconcile_remembered_values() -> Result<(), DomainError> {
    let old = synchronize_parameters(&["${text:abc} ${flag@boolean:true} ${choice@choice:A=a|B=b} ${radio@radio:A=a|B=b} ${int@integer:2} ${num@number:3} ${keep:old} ${removed:x} ${private:old}"], &[])?;
    let mut overrides = BTreeMap::from([
        ("text".into(), json!("")),
        ("flag".into(), json!("FALSE")),
        ("choice".into(), json!("b")),
        ("radio".into(), json!("b")),
        ("int".into(), json!("bad")),
        ("num".into(), json!("1e999")),
        ("keep".into(), json!("working")),
        ("removed".into(), json!("gone")),
        ("private".into(), json!("sensitive")),
    ]);
    let effective = resolve_effective_parameter_values(&old, Some(&overrides), None);
    assert_eq!(effective["text"], "");
    assert_eq!(effective["flag"], false);
    assert_eq!(effective["int"], "2");
    assert_eq!(effective["num"], "3");
    assert!(parameter_values_equal(
        &old[1],
        &json!("TRUE"),
        &json!(true)
    ));
    assert_eq!(
        normalize_remembered_value(&old[4], &json!("")),
        Some(json!(""))
    );
    assert_eq!(normalize_remembered_value(&old[4], &json!(" 2")), None);
    assert_eq!(
        normalize_remembered_value(&old[4], &json!("9223372036854775808")),
        None
    );
    let new = synchronize_parameters(&["${text:new} ${flag@boolean:true} ${choice@choice:A=a} ${radio@radio:A=a} ${int@integer:2} ${num@number:3} ${keep:old} ${private@secret:old}"], &old)?;
    let stale = resolve_effective_parameter_values(&new, Some(&overrides), None);
    assert_eq!(stale["choice"], "a");
    assert_eq!(stale["radio"], "a");
    assert_eq!(stale["private"], "old");
    let mut device = ParameterDefinition::new("device", "Device");
    device.kind = ParameterKind::AndroidDevice;
    assert_eq!(normalize_remembered_value(&device, &json!("serial")), None);
    assert!(resolve_effective_parameter_values(&[device], None, None).is_empty());
    assert!(reconcile_parameter_overrides(&old, &new, &mut overrides));
    assert_eq!(
        overrides,
        BTreeMap::from([
            ("flag".into(), json!(false)),
            ("keep".into(), json!("working"))
        ])
    );
    let effective = resolve_effective_parameter_values(&new, Some(&overrides), None);
    assert_eq!(effective["text"], "new");
    assert_eq!(effective["choice"], "a");
    assert_eq!(effective["radio"], "a");
    assert_eq!(effective["private"], "old");
    assert!(!reconcile_parameter_overrides(&new, &new, &mut overrides));
    Ok(())
}
