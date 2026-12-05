use std::collections::{BTreeMap, HashMap};

use poptools_domain::{
    render_template, rewrite_parameter_defaults, synchronize_parameters, update_parameter_default,
    validate_parameter_value, DomainError, ParameterChoice, ParameterDefinition, ParameterKind,
    ParameterOption,
};
use serde_json::{json, Value};

#[test]
fn all_control_types_and_legacy_placeholders() -> Result<(), DomainError> {
    use ParameterKind::*;
    let cases = [
        ("名称", Text, json!("")),
        ("名称:示例", Text, json!("示例")),
        ("name=old:default", Text, json!("old:default")),
        ("text@text:X=1|Y=2", Text, json!("X=1|Y=2")),
        ("说明@multiline:one\ntwo", Multiline, json!("one\ntwo")),
        ("次数@integer:+0002", Integer, json!("+0002")),
        ("scale@number:-.5E+20", Number, json!("-.5E+20")),
        ("enabled@boolean", Boolean, json!(false)),
        ("enabled@boolean:TrUe", Boolean, json!(true)),
        ("enabled@boolean=false", Boolean, json!(false)),
        ("mode@choice:开发=dev", Choice, json!("dev")),
        ("mode:开发=dev|生产=prod", Choice, json!("dev")),
        ("开发=dev|生产=prod", Choice, json!("dev")),
        ("mode@radio:A=1|B=2", Radio, json!("1")),
        ("file@file:C:\\目录\\a.txt", File, json!("C:\\目录\\a.txt")),
        ("folder@dir:./out", Directory, json!("./out")),
        ("token@secret:A=1|B=2", Secret, json!("A=1|B=2")),
    ];
    for (definition, kind, default) in cases {
        let template = format!("echo ${{{definition}}}");
        let params = synchronize_parameters(&[&template], &[])?;
        assert_eq!(params.len(), 1, "{definition}");
        assert_eq!(params[0].kind, kind, "{definition}");
        assert_eq!(params[0].default, default, "{definition}");
        let rendered = default
            .as_str()
            .map(str::to_owned)
            .unwrap_or_else(|| default.to_string());
        assert_eq!(
            render_template(&template, &HashMap::new())?,
            format!("echo {rendered}")
        );
    }
    Ok(())
}

#[test]
fn declarations_apply_across_templates_and_preserve_display_order() -> Result<(), DomainError> {
    let templates = [
        "echo ${before} ${开关} ${mode}",
        "  VAR mode = ${模式@radio:开发=dev|生产=prod}\r\n",
        "pVaL 开关: ${启用@boolean:false}\n",
    ];
    let params = synchronize_parameters(&templates, &[])?;
    let ids: Vec<_> = params.iter().map(|p| p.id.as_str()).collect();
    assert_eq!(ids, ["mode", "开关", "before"]);
    assert_eq!(params[0].label, "模式");
    assert_eq!(params[0].options[1].value(), "prod");
    assert_eq!(params[1].label, "启用");
    let template = format!("{}\r\n{}{}", templates[0], templates[1], templates[2]);
    let values = HashMap::from([("开关".into(), json!(true)), ("mode".into(), json!("prod"))]);
    assert_eq!(render_template(&template, &values)?, "echo  true prod\r\n");
    Ok(())
}

#[test]
fn validation_preserves_spelling_and_multiline_content() -> Result<(), DomainError> {
    let mut p = ParameterDefinition::new("value", "值");
    p.kind = ParameterKind::Integer;
    for v in [
        json!("+000001"),
        json!("-0"),
        json!(123),
        Value::Null,
        json!(""),
    ] {
        assert_eq!(validate_parameter_value(&p, &v)?, v);
    }
    for invalid in [json!(true), json!("1_0"), json!("１"), json!("1.0")] {
        assert!(validate_parameter_value(&p, &invalid).is_err());
    }
    p.kind = ParameterKind::Number;
    for text in [".25", "3.", "-1.34E+307", "+1e-4"] {
        assert_eq!(validate_parameter_value(&p, &json!(text))?, json!(text));
    }
    for text in ["inf", "NaN", "1.0 ", "1e", "1_000", "1e309", "-1.34E+567"] {
        assert!(validate_parameter_value(&p, &json!(text)).is_err());
    }
    p.kind = ParameterKind::Boolean;
    for v in [Value::Null, json!(""), json!("False"), json!(false)] {
        assert_eq!(validate_parameter_value(&p, &v)?, json!(false));
    }
    assert!(validate_parameter_value(&p, &json!(0)).is_err());
    for kind in [ParameterKind::Choice, ParameterKind::Radio] {
        p.kind = kind;
        p.options = vec![
            ParameterChoice::String("simple".into()),
            ParameterChoice::Option(ParameterOption {
                label: "One".into(),
                value: "1".into(),
            }),
        ];
        for v in [json!("simple"), json!(1)] {
            assert_eq!(validate_parameter_value(&p, &v)?, v);
        }
        assert!(validate_parameter_value(&p, &json!("One")).is_err());
    }
    let input = "first\n${unused} next {literal}";
    for kind in [
        ParameterKind::Text,
        ParameterKind::Multiline,
        ParameterKind::Secret,
        ParameterKind::Directory,
        ParameterKind::File,
        ParameterKind::AndroidDevice,
    ] {
        p.kind = kind;
        assert_eq!(validate_parameter_value(&p, &json!(input))?, json!(input));
    }
    let values = HashMap::from([("v".into(), json!(input))]);
    assert_eq!(render_template("${v@multiline}", &values)?, input);
    let bools = HashMap::from([("v".into(), json!(true)), ("b".into(), json!(true))]);
    assert_eq!(render_template("${v} ${b@boolean}", &bools)?, "True true");
    Ok(())
}

#[test]
fn rejects_invalid_types_names_choices_and_conflicts() {
    for template in [
        "${bad-name}",
        "${___}",
        "${name@bogus}",
        "${folder@directory}",
        "${phone@android_device}",
        "${n@number:1e309}",
        "${x@choice}",
        "${x@radio:a}",
        "${x@choice:label=}",
        "${x@choice:=value}",
        "${x:A=1|A=2}",
        "${file@dir:a=1|b=2}",
        "${n@integer:1.5}",
        "${n@number:NaN}",
        "${b@boolean:yes}",
        "${x@integer} ${x@number}",
        "${x@integer:3} ${x@integer:4}",
        "${x:a=1|b=2} ${x:a=1|c=2}",
        "Var v = ${Label}\npVal v = ${Other}\n",
    ] {
        assert!(
            synchronize_parameters(&[template], &[]).is_err(),
            "{template}"
        );
    }
}

#[test]
fn bare_refs_merge_and_existing_metadata_is_retained() -> Result<(), DomainError> {
    let mut previous = ParameterDefinition::new("x", "Original");
    previous.kind = ParameterKind::Secret;
    previous.placeholder = "custom prompt".into();
    let params = synchronize_parameters(&["${x} ${new} ${x:changed}"], &[previous])?;
    assert_eq!(params.len(), 2);
    assert_eq!(params[0].kind, ParameterKind::Secret);
    assert_eq!(params[0].label, "Original");
    assert_eq!(params[0].placeholder, "custom prompt");
    assert!(!params[0].required);
    assert_eq!(params[0].default, json!("changed"));
    assert!(params[1].required);
    let params = synchronize_parameters(&["Var x = ${NewLabel@file}\n"], &params)?;
    assert_eq!(params.len(), 1);
    assert_eq!(params[0].label, "NewLabel");
    assert_eq!(params[0].kind, ParameterKind::File);
    let params = synchronize_parameters(&["${x:A=1|B=2}"], &params)?;
    assert_eq!(params[0].kind, ParameterKind::Choice);
    let params = synchronize_parameters(&["${x}"], &params)?;
    assert_eq!(params[0].kind, ParameterKind::Text);
    assert!(params[0].options.is_empty());
    Ok(())
}

#[test]
fn default_edits_preserve_declarations_types_references_and_original_script(
) -> Result<(), DomainError> {
    let template = "echo ${path}\r\n  pVal path : ${目录@dir:C:/old} \t\r\necho ${path}";
    let updated = update_parameter_default(template, "path", "D:/新目录")?;
    assert_eq!(updated, template.replace("C:/old", "D:/新目录"));
    assert_eq!(
        render_template(&updated, &HashMap::new())?,
        "echo D:/新目录\r\necho D:/新目录"
    );
    assert_eq!(
        update_parameter_default(&updated, "path", "")?,
        template.replace(":C:/old", "")
    );
    assert_eq!(
        update_parameter_default("${v} ${v@integer=3} ${v}", "v", "01")?,
        "${v} ${v@integer:01} ${v}"
    );
    assert_eq!(
        update_parameter_default("${v} ${v}", "v", "a:b=c")?,
        "${v:a:b=c} ${v:a:b=c}"
    );
    for (s, id, value) in [
        ("${n@integer:1}", "n", "1.5"),
        ("${x}", "x", "a=1|b=2"),
        ("${x:A=1|B=2}", "x", "B"),
        ("${x}", "x", "a\nb"),
        ("${x}", "x", "{b}"),
        ("Var x=${Label}\n", "Label", "b"),
        ("${x}", "unknown", "b"),
    ] {
        assert!(update_parameter_default(s, id, value).is_err());
    }
    Ok(())
}

#[test]
fn typed_alias_uses_its_name_and_the_declared_control_kind() -> Result<(), DomainError> {
    let template = "Var key@text = ${次数@integer:2}\necho ${key}";
    let params = synchronize_parameters(&[template], &[])?;
    assert_eq!(params.len(), 1);
    assert_eq!(params[0].id, "key");
    assert_eq!(params[0].label, "次数");
    assert_eq!(params[0].kind, ParameterKind::Integer);
    let edited = update_parameter_default(template, "key", "03")?;
    assert_eq!(edited, template.replace("integer:2", "integer:03"));
    assert_eq!(render_template(&edited, &HashMap::new())?, "echo 03");
    assert!(synchronize_parameters(&["Var key@unknown = ${Label}"], &[]).is_err());
    Ok(())
}

#[test]
fn rewrites_boolean_and_choice_defaults_across_parts() -> Result<(), DomainError> {
    let parts = [
        "Var flag = ${Enabled@boolean:false}\r\nVar mode = ${Mode@radio:A=1|B=2|C=3}\n",
        "${flag} ${mode} ${choice:A=1|B=2|C=3}",
    ];
    let revised = rewrite_parameter_defaults(
        &parts,
        &BTreeMap::from([
            ("flag".into(), "true".into()),
            ("mode".into(), "3".into()),
            ("choice".into(), "2".into()),
        ]),
    )?;
    assert_eq!(
        revised,
        [
            "Var flag = ${Enabled@boolean:true}\r\nVar mode = ${Mode@radio:C=3|A=1|B=2}\n",
            "${flag} ${mode} ${choice:B=2|A=1|C=3}",
        ]
    );
    assert_eq!(
        update_parameter_default("${flag@boolean:true}", "flag", "false")?,
        "${flag@boolean:false}"
    );
    assert_eq!(
        update_parameter_default("${on=1|off=0}", "on", "0")?,
        "${on:off=0|on=1}"
    );
    assert_eq!(
        update_parameter_default("${x@choice:A=1|B=2}", "x", "2")?,
        "${x@choice:B=2|A=1}"
    );
    for (template, value) in [
        ("${x@boolean}", ""),
        ("${x@boolean}", "yes"),
        ("${x@radio:A=1}", "2"),
        ("${x@choice:A=1}", ""),
    ] {
        assert!(update_parameter_default(template, "x", value).is_err());
    }
    Ok(())
}
