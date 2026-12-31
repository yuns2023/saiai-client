//! SAIAI source contract tests that need no access to the client library's
//! internals: source pins and inventories read from the production files,
//! the SAIAI name residue and frozen text, scans of the boundary between
//! the kernel and the SAIAI side, and the SAIAI brand's values through its
//! public fields. They belong to the SAIAI program, not to the kernel.

use proxy_cli::{
    Brand, CertificateNames, ConfigNames, EnvironmentNames, OwnershipMarkers,
    PlaceholderIdentities, ScriptNames, ServiceNames, UpdateNames, UpdateSource,
};
use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::path::Path;

#[path = "../src/brand_saiai.rs"]
mod brand_saiai;
#[allow(dead_code)]
#[path = "support/source_scan.rs"]
mod source_scan;

use brand_saiai::SAIAI_BRAND;
use source_scan::*;

const PLACEHOLDER_JWT: &str = "eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJlbWFpbCI6InNhaWFpLWxvY2FsLXByb3h5QGludmFsaWQiLCJleHAiOjQxMDI0NDQ4MDAsImh0dHBzOi8vYXBpLm9wZW5haS5jb20vYXV0aCI6eyJjaGF0Z3B0X3BsYW5fdHlwZSI6InBsdXMiLCJjaGF0Z3B0X3VzZXJfaWQiOiJzYWlhaS1sb2NhbC1wcm94eS11c2VyIiwiY2hhdGdwdF9hY2NvdW50X2lkIjoic2FpYWktbG9jYWwtcHJveHktYWNjb3VudCJ9fQ.c2FpYWktbG9jYWwtcHJveHk";

/// The SAIAI values of every brand field, written out by hand. A refactor
/// may move or rename the fields, never change these values.
#[test]
fn saiai_brand_values_are_frozen() {
    let brand = &SAIAI_BRAND;
    assert_eq!(brand.binary_name, "saiai");
    assert_eq!(brand.product_name, "SAIAI");
    assert_eq!(brand.home_dir_name, ".saiai");
    assert_eq!(brand.windows_app_dir_name, "SAIAI");
    assert_eq!(brand.config.filename, "config.json");
    assert_eq!(brand.config.version, 2);
    assert_eq!(brand.config.temp_file_infix, "saiai-tmp");
    assert_eq!(brand.config.type_name, "SaiaiConfig");
    let env = &brand.env;
    assert_eq!(
        [
            env.home,
            env.install_dir,
            env.skip_start,
            env.binary_updated,
            env.upstream_proxy,
            env.chatgpt_timezone,
            env.chatgpt_bin,
            env.desktop_bin,
            env.chatgpt_chat_passthrough,
            env.desktop_browser_use,
            env.openai_trace,
            env.openai_trace_path,
            env.proxy_verbose,
            env.claude_desktop_allow_untested,
        ],
        [
            "SAIAI_HOME",
            "SAIAI_INSTALL_DIR",
            "SAIAI_SKIP_START",
            "SAIAI_BINARY_UPDATED",
            "SAIAI_UPSTREAM_PROXY",
            "SAIAI_CHATGPT_TIMEZONE",
            "SAIAI_CHATGPT_BIN",
            "SAIAI_DESKTOP_BIN",
            "SAIAI_CHATGPT_CHAT_PASSTHROUGH",
            "SAIAI_DESKTOP_BROWSER_USE",
            "SAIAI_OPENAI_TRACE",
            "SAIAI_OPENAI_TRACE_PATH",
            "SAIAI_PROXY_VERBOSE",
            "SAIAI_CLAUDE_DESKTOP_ALLOW_UNTESTED",
        ]
    );
    let certificates = &brand.certificates;
    assert_eq!(certificates.ca_cert_filename, "saiai-ca.crt");
    assert_eq!(certificates.ca_key_filename, "saiai-ca.key");
    assert_eq!(
        certificates.ca_common_name_prefix,
        "SAIAI local installation CA"
    );
    assert_eq!(certificates.ca_organization, "SAIAI");
    assert_eq!(certificates.nss_nickname, "saiai-local-proxy");
    assert_eq!(certificates.tls_leaf_salt, b"SAIAI local proxy TLS leaf v1");
    assert_eq!(certificates.control_host, "certificate.saiai.local");
    assert_eq!(certificates.spki_header, "x-saiai-leaf-spki-sha256");
    let service = &brand.service;
    assert_eq!(service.systemd_unit_prefix, "saiai");
    assert_eq!(service.launchd_label, "top.saiai.local-proxy");
    assert_eq!(service.pid_filename, "saiai.pid");
    assert_eq!(service.lock_filename, "saiai.lock");
    assert_eq!(service.log_filename, "saiai.log");
    let update = &brand.update;
    assert!(matches!(
        update.source,
        UpdateSource::GatewayChannel {
            channel_path: "saiai-cli"
        }
    ));
    assert_eq!(update.asset_prefix, "saiai-");
    assert_eq!(update.candidate_prefix, ".saiai-update-");
    assert_eq!(update.backup_prefix, "saiai.bak-");
    assert_eq!(update.status_filename, ".saiai-update-status.txt");
    assert_eq!(
        update.windows_setup_command,
        Some("irm https://api.saiai.top/saiai-cli/setup.ps1 | iex; Invoke-Saiai")
    );
    assert_eq!(update.release_page, None);
    let markers = &brand.markers;
    assert_eq!(
        markers.codex_ide_env_begin,
        "# BEGIN SAIAI CODEX IDE (managed)"
    );
    assert_eq!(markers.codex_ide_env_end, "# END SAIAI CODEX IDE (managed)");
    assert_eq!(markers.vscode_proxy, "// SAIAI managed VSCode proxy: ");
    let placeholders = &brand.placeholders;
    assert_eq!(placeholders.codex_account_id, "saiai-local-proxy-account");
    assert_eq!(placeholders.codex_token, PLACEHOLDER_JWT);
    assert_eq!(
        placeholders.legacy_codex_token_prefix,
        "saiai-local-proxy-placeholder-"
    );
    assert_eq!(placeholders.desktop_token_prefix, "saiai-desktop-");
    assert_eq!(
        placeholders.claude_desktop_token_prefix,
        "saiai-desktop-claude-"
    );
    assert_eq!(placeholders.claude_desktop_session_prefix, "saiai-local-");
    assert_eq!(
        placeholders.desktop_email,
        "saiai-local-proxy@example.invalid"
    );
    assert_eq!(placeholders.synthetic_id_prefix, "saiai-local");
    // The client proof protocol's files and header, as the SAIAI extension
    // declares them (its constants are pinned with the extension).
    {
        let family = |name| proxy_cli::StateFile {
            name,
            backups: true,
            atomic_temporaries: true,
        };
        assert_eq!(
            proxy_cli::GatewayExtension::owned_state_files(&saiai::gateway_saiai::SAIAI_GATEWAY),
            [
                family("client-device-key"),
                family("client-device.json"),
                family("client-device.lock"),
                family("client-device-key.corrupt"),
            ]
        );
        assert_eq!(
            proxy_cli::GatewayExtension::signature_headers(&saiai::gateway_saiai::SAIAI_GATEWAY),
            ["x-saiai-client-proof"]
        );
    }
    assert_eq!(certificates.ca_backup_prefix, "saiai-ca.");
    // SAIAI turns the Native Chat relay on with exactly its brand names and
    // the historical placeholder device proof it never forwards.
    assert_eq!(
        proxy_cli::GatewayExtension::native_chat(&saiai::gateway_saiai::SAIAI_GATEWAY),
        Some(proxy_cli::NativeChatProtocol {
            updates_path: "/backend-api/saiai/chat-updates",
            preference_restored_header: "x-saiai-chat-preference-restored",
            rejected_device_proofs: &["saiai-local-proxy"],
        })
    );
    assert_eq!(
        proxy_cli::GatewayExtension::native_chat(&proxy_cli::NoGatewayExtension),
        None
    );
    assert_eq!(brand.winhttp_agent, "SAIAI");
    assert_eq!(brand.codex_daemon_client_name, "saiai_daemon_check");
    assert!(!brand.refuse_foreign_profiles);
    assert_eq!(brand.scripts.env_prefix, "SAIAI_");
    assert_eq!(brand.scripts.identifier_prefix, "Saiai");
    assert_eq!(brand.sensitive_inbound_headers, ["x-saiai-client-proof"]);
}

#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
enum Reference {
    /// A string literal naming the variable (Rust `env::var`, `.env`, …).
    Literal,
    /// A script reading it (`$env:`, `${env:}`, `${…}`, `$…`, `%…%`).
    Script,
}

/// `SAIAI_*` environment variable references in production text.
fn saiai_environment_references(text: &str) -> BTreeSet<(String, Reference)> {
    let mut found = BTreeSet::new();
    for (index, _) in text.match_indices("SAIAI_") {
        let name = text[index..]
            .chars()
            .take_while(|ch| ch.is_ascii_uppercase() || ch.is_ascii_digit() || *ch == '_')
            .collect::<String>();
        let before = &text[..index];
        let after = &text[index + name.len()..];
        // Names are all-uppercase; `SAIAI_Foo` is not a reference to `SAIAI_F`.
        if after.starts_with(|ch: char| ch.is_ascii_alphanumeric()) {
            continue;
        }
        let reference = if (before.ends_with('"') && after.starts_with('"'))
            || (before.ends_with('\'') && after.starts_with('\''))
        {
            Reference::Literal
        } else if before.ends_with("$env:")
            || (before.ends_with("${env:") && after.starts_with('}'))
            || (before.ends_with("${") && (after.starts_with('}') || after.starts_with(':')))
            || (before.ends_with('$') && !before.ends_with("\\$"))
            || (before.ends_with('%') && after.starts_with('%'))
        {
            Reference::Script
        } else {
            continue;
        };
        found.insert((name, reference));
    }
    found
}

/// Variable name → production files referencing it.
fn environment_inventory(sources: &BTreeMap<String, String>) -> BTreeMap<String, BTreeSet<String>> {
    let mut inventory = BTreeMap::<String, BTreeSet<String>>::new();
    for (file, text) in sources {
        for (name, _) in saiai_environment_references(text) {
            inventory.entry(name).or_default().insert(file.clone());
        }
    }
    inventory
}

#[test]
fn source_scanner_ignores_comments_and_tests_and_sees_every_consumer() {
    let sample = r#"env::var("SAIAI_A"); .env('SAIAI_B', x); $env:SAIAI_C; ${env:SAIAI_D};
${SAIAI_E:-x} "$SAIAI_F" %SAIAI_G% const SAIAI_NOT_ENV: &str = "x"; "__SAIAI_NULL__" $SAIAI_Foo"#;
    assert_eq!(
        saiai_environment_references(sample)
            .into_iter()
            .map(|(name, _)| name)
            .collect::<Vec<_>>(),
        [
            "SAIAI_A", "SAIAI_B", "SAIAI_C", "SAIAI_D", "SAIAI_E", "SAIAI_F", "SAIAI_G"
        ]
    );

    // A name kept only in a comment or a test item is not a production use,
    // while production code after a test item is still scanned.
    let rust = "fn a() { let _ = \"// not a comment SAIAI_KEEP\"; }
// env::var(\"SAIAI_COMMENT\")
/* env::var(\"SAIAI_BLOCK\") */
/* outer /* inner */ env::var(\"SAIAI_NESTED\") */
#[cfg(test)]
fn sized(_: [u8; 1]) { env::var(\"SAIAI_TEST_ARRAY\"); }
#[cfg(test)]
fn helper() { env::var(\"SAIAI_TEST_FN\"); }
#[cfg(test)]
mod tests { fn t() { let _ = \"}\"; let _ = '{'; env::var(\"SAIAI_TEST_MOD\"); } }
#[cfg(test)]
mod declared;
fn after<'a>(_: &'a str) { env::var(\"SAIAI_AFTER\"); let _ = r#\"{\"SAIAI_RAW\"}\"#; }
";
    let names = saiai_environment_references(&production_text(rust, "rs"))
        .into_iter()
        .map(|(name, _)| name)
        .collect::<Vec<_>>();
    assert_eq!(names, ["SAIAI_AFTER", "SAIAI_RAW"]);
    let script = "# $env:SAIAI_COMMENT\n$x = $env:SAIAI_READ\n";
    assert_eq!(
        saiai_environment_references(&production_text(script, "ps1")),
        BTreeSet::from([("SAIAI_READ".to_string(), Reference::Script)])
    );

    // Renaming the variable in one consumer is visible even though another
    // consumer still uses the old name.
    let before = BTreeMap::from([
        ("a.rs".to_string(), "env::var(\"SAIAI_HOME\")".to_string()),
        ("b.rs".to_string(), "env::var(\"SAIAI_HOME\")".to_string()),
    ]);
    let mut after = before.clone();
    after.insert("b.rs".into(), "env::var(\"AITP_HOME\")".into());
    assert_ne!(
        environment_inventory(&before),
        environment_inventory(&after)
    );
    assert_eq!(
        environment_inventory(&after)["SAIAI_HOME"],
        BTreeSet::from(["a.rs".to_string()])
    );
}

/// Every `SAIAI_*` environment variable the client reads or hands to its own
/// helper processes and scripts, with the production files that spell it.
/// Names owned by the brand are spelled only in `brand_saiai.rs`; their
/// users are pinned by `brand_environment_fields_are_used_by_the_kernel`
/// and `brand_environment_call_sites_are_pinned`.
/// Users, installers, services and older clients set these names; renaming
/// or dropping one anywhere is a breaking change, and adding one should be a
/// conscious decision recorded here.
#[test]
fn saiai_environment_variable_inventory_is_frozen() {
    let expected: &[(&str, &[&str])] = &[
        // Prefix of the program's helper script variables (see
        // `helper_environment_variables_are_written_and_read`).
        ("SAIAI_", &["brand_saiai.rs"]),
        ("SAIAI_BINARY_UPDATED", &["brand_saiai.rs"]),
        ("SAIAI_CHATGPT_BIN", &["brand_saiai.rs"]),
        ("SAIAI_CHATGPT_CHAT_PASSTHROUGH", &["brand_saiai.rs"]),
        ("SAIAI_CHATGPT_TIMEZONE", &["brand_saiai.rs"]),
        ("SAIAI_CLAUDE_DESKTOP_ALLOW_UNTESTED", &["brand_saiai.rs"]),
        ("SAIAI_DESKTOP_BIN", &["brand_saiai.rs"]),
        ("SAIAI_DESKTOP_BROWSER_USE", &["brand_saiai.rs"]),
        ("SAIAI_HOME", &["brand_saiai.rs"]),
        ("SAIAI_INSTALL_DIR", &["brand_saiai.rs"]),
        ("SAIAI_OPENAI_TRACE", &["brand_saiai.rs"]),
        ("SAIAI_OPENAI_TRACE_PATH", &["brand_saiai.rs"]),
        ("SAIAI_PROXY_VERBOSE", &["brand_saiai.rs"]),
        ("SAIAI_SKIP_START", &["brand_saiai.rs"]),
        ("SAIAI_UPSTREAM_PROXY", &["brand_saiai.rs"]),
    ];
    let found = environment_inventory(&cli_sources());
    let found = found
        .iter()
        .map(|(name, files)| {
            (
                name.as_str(),
                files.iter().map(String::as_str).collect::<Vec<_>>(),
            )
        })
        .collect::<BTreeMap<_, _>>();
    let expected = expected
        .iter()
        .map(|(name, files)| (*name, files.to_vec()))
        .collect::<BTreeMap<_, _>>();
    assert_eq!(found, expected);
}

// ------------------------------------------------ kernel interface lookups
//
// The pins below name kernel functions, types, modules and literals, never
// the kernel file that holds them: AITP may move code between files freely
// (a refactor), while the values and the call sites stay pinned.

/// Production sources by owner, as in [`cli_sources`]: the kernel's (below
/// `kernel/src`) and the SAIAI program's. Kernel files that hold only tests
/// are left out: `cli_sources` skips `*_tests.*`, and `read` drops every
/// file declared by a `#[cfg(test)] mod name;` (and what those declare),
/// every `tests.rs` and everything below a `tests` directory, so a name
/// found in `kernel` is production code.
struct ProductionSources {
    kernel: BTreeMap<String, String>,
    program: BTreeMap<String, String>,
    /// The module name each kernel file defines (see `module_declarations`).
    modules: BTreeMap<String, String>,
    /// `kernel`'s texts as the pins compare them (see `comparable`).
    kernel_comparable: BTreeMap<String, String>,
}

/// Where a contract literal must be.
#[derive(Clone, Copy)]
enum Home {
    /// Any kernel production source.
    Kernel,
    /// The kernel function with this key (see `kernel_functions`), or one
    /// it calls directly (see `function_contains`).
    Function(&'static str),
    /// This SAIAI program source (below `tools/saiai-cli/src`).
    Program(&'static str),
}
use Home::{Function, Kernel, Program};

impl std::fmt::Debug for Home {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Kernel => write!(formatter, "the kernel's production sources"),
            Function(key) => write!(formatter, "kernel fn {key}"),
            Program(file) => write!(formatter, "tools/saiai-cli/src/{file}"),
        }
    }
}

impl Home {
    fn contains(self, sources: &ProductionSources, needle: &str) -> bool {
        match self {
            Kernel => sources
                .kernel_comparable
                .iter()
                .any(|(file, text)| text.contains(&comparable(file, needle))),
            Function(key) => sources.function_contains(key, &[needle]),
            Program(file) => comparable(
                file,
                sources
                    .program
                    .get(file)
                    .unwrap_or_else(|| panic!("SAIAI program source {file} disappeared")),
            )
            .contains(&comparable(file, needle)),
        }
    }
}

/// `text` (from source `file`, or a needle meant for it) as pins compare it:
/// for Rust, every whitespace run outside string and char literals becomes
/// one space, so re-indented code (moved into a module, `impl` block or
/// helper) still matches while literal bytes stay exact; other files as is.
fn comparable(file: &str, text: &str) -> String {
    if !file.ends_with(".rs") {
        return text.to_string();
    }
    let mut output = String::with_capacity(text.len());
    let mut literals = rust_literal_ranges(text).into_iter().peekable();
    let mut space = false;
    let mut index = 0;
    while index < text.len() {
        if let Some(range) = literals.next_if(|range| range.start == index) {
            if space {
                output.push(' ');
                space = false;
            }
            output.push_str(&text[range.clone()]);
            index = range.end;
            continue;
        }
        let ch = text[index..].chars().next().unwrap();
        if ch.is_whitespace() {
            space = true;
        } else {
            if space {
                output.push(' ');
                space = false;
            }
            output.push(ch);
        }
        index += ch.len_utf8();
    }
    if space {
        output.push(' ');
    }
    output
}

/// Rust `text` without whitespace outside literals.
fn without_code_whitespace(text: &str) -> String {
    let mask = literal_mask(text);
    text.char_indices()
        .filter(|(index, ch)| mask[*index] || !ch.is_whitespace())
        .map(|(_, ch)| ch)
        .collect()
}

/// Every `mod name;` (a module in its own file) declared in the Rust source
/// `file` below `kernel/src` (name as in [`cli_sources`]), among the source
/// names `names`: (declared file, module name, whether it is test-only, i.e.
/// under `#[cfg(test)]` or `#[cfg(all(test, ...))]`). The file is the
/// `#[path]` value relative to `file`'s directory, else `name.rs` or
/// `name/mod.rs` in `file`'s module directory (its own directory for
/// `lib.rs`, `main.rs` and `mod.rs`, else `dir/stem/`). Declarations inside
/// inline modules are not modelled (and `#[path]` there is refused by the
/// file-reference scan).
fn module_declarations(
    file: &str,
    text: &str,
    names: &BTreeSet<String>,
) -> Vec<(String, String, bool)> {
    let text = strip_rust_comments(text);
    let mask = literal_mask(&text);
    let bytes = text.as_bytes();
    let ident = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'_';
    let (directory, stem) = match file.rsplit_once('/') {
        Some((directory, name)) => (format!("{directory}/"), name),
        None => (String::new(), file),
    };
    let stem = stem.strip_suffix(".rs").unwrap_or(stem);
    let module_directory = if matches!(stem, "lib" | "main" | "mod") {
        directory.clone()
    } else {
        format!("{directory}{stem}/")
    };
    let mut found = Vec::new();
    for (start, _) in text.match_indices("mod") {
        let after = start + "mod".len();
        if mask[start]
            || (start > 0 && ident(bytes[start - 1]))
            || !bytes.get(after).is_some_and(u8::is_ascii_whitespace)
        {
            continue;
        }
        let rest = text[after..].trim_start();
        let name_length = rest.bytes().take_while(|byte| ident(*byte)).count();
        let name = &rest[..name_length];
        if name.is_empty() || !rest[name_length..].trim_start().starts_with(';') {
            continue;
        }
        let boundary = (0..start)
            .rev()
            .find(|index| !mask[*index] && matches!(bytes[*index], b'{' | b'}' | b';'))
            .map_or(0, |index| index + 1);
        let attributes = without_code_whitespace(&text[boundary..start]);
        let test_only =
            attributes.contains("#[cfg(test)]") || attributes.contains("#[cfg(all(test,");
        let declared = match attributes
            .split_once("#[path=\"")
            .and_then(|(_, value)| value.split_once('"'))
        {
            Some((path, _)) => normalize_relative(&format!("{directory}{path}")),
            None => [
                format!("{module_directory}{name}.rs"),
                format!("{module_directory}{name}/mod.rs"),
            ]
            .into_iter()
            .find(|candidate| names.contains(candidate)),
        };
        if let Some(declared) = declared {
            found.push((declared, name.to_string(), test_only));
        }
    }
    found
}

/// `a/b/../c.rs` as `a/c.rs`; `None` if it leaves the root.
fn normalize_relative(path: &str) -> Option<String> {
    let mut parts = Vec::new();
    for segment in path.split('/') {
        match segment {
            ".." => {
                parts.pop()?;
            }
            "." | "" => {}
            name => parts.push(name),
        }
    }
    Some(parts.join("/"))
}

impl ProductionSources {
    fn read() -> Self {
        let kernel_root = Path::new(env!("CARGO_MANIFEST_DIR")).join("kernel/src");
        let names = kernel_files();
        let raw = names
            .iter()
            .filter(|name| name.ends_with(".rs"))
            .map(|name| {
                let text = fs::read_to_string(kernel_root.join(name)).unwrap();
                (name.clone(), text.replace("\r\n", "\n"))
            })
            .collect::<BTreeMap<_, _>>();
        let (mut kernel, mut program) = (BTreeMap::new(), BTreeMap::new());
        for (name, text) in cli_sources() {
            if names.contains(&name) {
                kernel.insert(name, text);
            } else {
                program.insert(name, text);
            }
        }
        Self::from_parts(kernel, program, &raw)
    }

    /// `kernel`/`program` as from [`cli_sources`]; `raw` the kernel's Rust
    /// sources before test items were removed (for the declarations).
    fn from_parts(
        mut kernel: BTreeMap<String, String>,
        program: BTreeMap<String, String>,
        raw: &BTreeMap<String, String>,
    ) -> Self {
        let names = raw.keys().cloned().collect::<BTreeSet<_>>();
        let declarations = raw
            .iter()
            .map(|(file, text)| (file.clone(), module_declarations(file, text, &names)))
            .collect::<BTreeMap<_, _>>();
        // Test-only files, and everything they declare in turn.
        let mut test_only = declarations
            .values()
            .flatten()
            .filter(|(_, _, test)| *test)
            .map(|(file, _, _)| file.clone())
            .collect::<BTreeSet<_>>();
        loop {
            let more = test_only
                .iter()
                .flat_map(|file| declarations.get(file).into_iter().flatten())
                .map(|(file, _, _)| file.clone())
                .filter(|file| !test_only.contains(file))
                .collect::<Vec<_>>();
            if more.is_empty() {
                break;
            }
            test_only.extend(more);
        }
        // Files a `#[cfg(test)] mod tests { mod x; }` reaches are not seen
        // as declarations (inline modules are not modelled): a `tests.rs`
        // or anything below a `tests` directory is test-only too.
        kernel.retain(|file, _| {
            let mut parts = file.rsplit('/');
            let named_tests =
                parts.next() == Some("tests.rs") || parts.any(|directory| directory == "tests");
            !named_tests && !test_only.contains(file)
        });
        let mut modules = BTreeMap::new();
        for file in kernel.keys() {
            let mut parts = file.rsplit('/');
            let last = parts.next().unwrap();
            let conventional = match last.strip_suffix(".rs") {
                Some("mod") => parts.next().unwrap_or(last),
                Some(stem) => stem,
                None => last,
            };
            let declared = declarations
                .values()
                .flatten()
                .find(|(declared, _, _)| declared == file)
                .map(|(_, name, _)| name.as_str());
            modules.insert(file.clone(), declared.unwrap_or(conventional).to_string());
        }
        let kernel_comparable = kernel
            .iter()
            .map(|(file, text)| (file.clone(), comparable(file, text)))
            .collect();
        Self {
            kernel,
            program,
            modules,
            kernel_comparable,
        }
    }

    /// Every definition of the function `key` in the kernel's production
    /// sources, as (file, text). `key` is `name` (anywhere) or `Owner::name`:
    /// in an `impl Owner` / `impl Trait for Owner` block, or in the module
    /// `Owner` (a file declared `mod Owner;`, with or without `#[path]`, or
    /// by convention `Owner.rs` / `Owner/mod.rs`; that file's `impl` blocks
    /// included). Inline `mod Owner { }` blocks are not searched.
    fn kernel_functions(&self, key: &str) -> Vec<(&str, &str)> {
        let (owner, name) = match key.rsplit_once("::") {
            Some((owner, name)) => (Some(owner), name),
            None => (None, key),
        };
        let signature = format!("fn {name}(");
        let generic_signature = format!("fn {name}<");
        let mut found = Vec::new();
        for (file, text) in &self.kernel {
            if !text.contains(&signature) && !text.contains(&generic_signature) {
                continue;
            }
            let scopes = match owner {
                None => vec![text.as_str()],
                Some(owner) if self.modules.get(file).is_some_and(|module| module == owner) => {
                    vec![text.as_str()]
                }
                Some(owner) => impl_blocks(text)
                    .into_iter()
                    .filter(|(self_type, _)| self_type == owner)
                    .map(|(_, block)| block)
                    .collect(),
            };
            for scope in scopes {
                for body in function_texts(scope, name) {
                    found.push((file.as_str(), body));
                }
            }
        }
        found
    }

    /// The one definition of `key` (see `kernel_functions`): its file and
    /// texts. Several definitions are accepted only as `#[cfg(...)]`
    /// variants of one function: one file, the same enclosing block, each
    /// with a `cfg` attribute.
    fn unique_kernel_function(&self, key: &str) -> Result<(&str, Vec<&str>), String> {
        let found = self.kernel_functions(key);
        let files = found.iter().map(|(file, _)| *file).collect::<BTreeSet<_>>();
        let file = match files.len() {
            0 => {
                return Err(format!(
                    "fn {key} is not defined in any kernel production source"
                ));
            }
            1 => *files.first().unwrap(),
            _ => {
                return Err(format!(
                    "fn {key} is defined in several kernel files {files:?}; name it Owner::{key}"
                ));
            }
        };
        let text = &self.kernel[file];
        if found.len() > 1 {
            let mask = literal_mask(text);
            let scopes = found
                .iter()
                .map(|(_, body)| cfg_variant_scope(text, &mask, body))
                .collect::<Vec<_>>();
            if scopes.iter().any(Option::is_none)
                || scopes.iter().collect::<BTreeSet<_>>().len() > 1
            {
                return Err(format!(
                    "fn {key} is defined {} times in kernel {file}, not only as #[cfg(...)] variants of one function",
                    found.len()
                ));
            }
        }
        Ok((file, found.into_iter().map(|(_, body)| body).collect()))
    }

    /// Whether the function `key` (unique, else this panics) contains one of
    /// `needles` (compared as by `comparable`), or a function it calls
    /// directly does (see `direct_callees`; the callee must be unique too).
    /// The callee step lets AITP extract a helper; a needle must therefore
    /// be a complete read or call expression (`env::var(BRAND.env.x)`), not
    /// a bare field that a helper's message could also name.
    fn function_contains(&self, key: &str, needles: &[&str]) -> bool {
        let (file, bodies) = self
            .unique_kernel_function(key)
            .unwrap_or_else(|error| panic!("{error}"));
        let holds = |file: &str, bodies: &[&str]| {
            bodies.iter().any(|body| {
                let body = comparable(file, body);
                needles
                    .iter()
                    .any(|needle| body.contains(&comparable(file, needle)))
            })
        };
        holds(file, &bodies)
            || bodies
                .iter()
                .flat_map(|body| direct_callees(body))
                .collect::<BTreeSet<_>>()
                .iter()
                .any(|callee| {
                    self.unique_kernel_function(callee)
                        .is_ok_and(|(file, bodies)| holds(file, &bodies))
                })
    }
}

/// For a function `body` (a slice of `text`, `mask` its literal mask) that
/// carries a `#[cfg(...)]` attribute outside literals, the start of its
/// enclosing block (0 at the top level); `None` without one.
fn cfg_variant_scope(text: &str, mask: &[bool], body: &str) -> Option<usize> {
    let start = body.as_ptr() as usize - text.as_ptr() as usize;
    let bytes = text.as_bytes();
    let boundary = (0..start)
        .rev()
        .find(|index| !mask[*index] && matches!(bytes[*index], b'{' | b'}' | b';'))
        .map_or(0, |index| index + 1);
    let attributes = text[boundary..start]
        .char_indices()
        .filter(|(index, ch)| !mask[boundary + index] && !ch.is_whitespace())
        .map(|(_, ch)| ch)
        .collect::<String>();
    if !attributes.contains("#[cfg(") {
        return None;
    }
    let mut open = Vec::new();
    for index in 0..start {
        if mask[index] {
            continue;
        }
        match bytes[index] {
            b'{' => open.push(index),
            b'}' => {
                open.pop();
            }
            _ => {}
        }
    }
    Some(open.last().map_or(0, |index| index + 1))
}

/// Each `impl` item in production `text` (not `-> impl Trait` or an
/// `impl Trait` argument): its self type's name (`Name` in
/// `impl<T> Trait for path::Name<T> where ...`) and its block. Headers with
/// braces (const generic expressions) are not supported.
fn impl_blocks(text: &str) -> Vec<(String, &str)> {
    let mask = literal_mask(text);
    let bytes = text.as_bytes();
    let ident = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'_';
    let mut blocks = Vec::new();
    for (start, _) in text.match_indices("impl") {
        let after = start + "impl".len();
        if mask[start]
            || (start > 0 && ident(bytes[start - 1]))
            || bytes
                .get(after)
                .is_none_or(|byte| !(byte.is_ascii_whitespace() || *byte == b'<'))
        {
            continue;
        }
        // An item starts after a block, a `;`, an attribute or `unsafe`.
        let before = text[..start].trim_end();
        if !(before.is_empty()
            || before.ends_with(['{', '}', ';', ']'])
            || before.ends_with("unsafe"))
        {
            continue;
        }
        let Some(open) = (after..text.len()).find(|&index| !mask[index] && bytes[index] == b'{')
        else {
            continue;
        };
        let mut depth = 0_usize;
        let mut close = text.len();
        for index in open..text.len() {
            if mask[index] {
                continue;
            }
            match bytes[index] {
                b'{' => depth += 1,
                b'}' => {
                    depth -= 1;
                    if depth == 0 {
                        close = index + 1;
                        break;
                    }
                }
                _ => {}
            }
        }
        if let Some(name) = self_type_name(&text[after..open]) {
            blocks.push((name, &text[open..close]));
        }
    }
    blocks
}

/// The self type's name in an `impl` header (the text between `impl` and
/// the block): generic arguments and a `where` clause are dropped, the type
/// after `for` is taken if there is one (references, `mut`, `dyn` and
/// lifetimes skipped), and its last path segment named.
fn self_type_name(header: &str) -> Option<String> {
    let mut flat = String::new();
    let mut depth = 0_usize;
    let mut previous = ' ';
    for ch in header.chars() {
        match ch {
            '<' => depth += 1,
            '>' if previous != '-' => depth = depth.saturating_sub(1),
            _ if depth == 0 => flat.push(if ch == '&' { ' ' } else { ch }),
            _ => {}
        }
        previous = ch;
    }
    let words = flat
        .split_whitespace()
        .take_while(|word| *word != "where")
        .collect::<Vec<_>>();
    let words = match words.iter().rposition(|word| *word == "for") {
        Some(index) => &words[index + 1..],
        None => &words[..],
    };
    let path = words
        .iter()
        .find(|word| !matches!(**word, "mut" | "dyn" | "unsafe") && !word.starts_with('\''))?;
    let name = path.rsplit("::").next()?;
    (!name.is_empty()).then(|| name.to_string())
}

/// Functions a body calls directly as a plain function, outside literals:
/// `name(` as `name`, `owner::name(` as `owner::name` (a module or type
/// key for `kernel_functions`; `crate::`/`self::`/`super::` paths keep
/// only the name). Method calls (`.name(`), macros (`name!(`) and the
/// function's own signature are not calls.
fn direct_callees(body: &str) -> BTreeSet<String> {
    let mask = literal_mask(body);
    let bytes = body.as_bytes();
    let ident = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'_';
    let mut names = BTreeSet::new();
    for (open, _) in body.match_indices('(') {
        if mask[open] {
            continue;
        }
        let start = (0..open)
            .rev()
            .take_while(|index| ident(bytes[*index]))
            .last()
            .unwrap_or(open);
        if start == open || bytes[start].is_ascii_digit() {
            continue;
        }
        let name = &body[start..open];
        let before = body[..start].trim_end();
        if before.ends_with('.') || before.ends_with("fn") {
            continue;
        }
        let key = match before.strip_suffix("::") {
            Some(path) => {
                let owner_start = path
                    .bytes()
                    .rposition(|byte| !ident(byte))
                    .map_or(0, |index| index + 1);
                match &path[owner_start..] {
                    "crate" | "self" | "super" | "" => name.to_string(),
                    owner => format!("{owner}::{name}"),
                }
            }
            None => name.to_string(),
        };
        names.insert(key);
    }
    names
}

/// The function lookup behind the call-site and literal pins, on a scratch
/// kernel: test-only files (declared under `#[cfg(test)]`, and what they
/// declare) are not production code; `Owner::name` follows `impl` self types
/// and declared module names; only `#[cfg]` variants in one block may share
/// a name; a callee is followed one level, by its path; comparison keeps
/// literal bytes.
#[test]
fn kernel_function_lookup_sees_one_production_definition() {
    let raw = [
        (
            "lib.rs",
            "mod a;\nmod b;\nmod m;\n#[cfg(test)]\nmod brand_test;\n#[path = \"desktop/claude.rs\"]\nmod claude_desktop;\n",
        ),
        (
            "a.rs",
            r##"
pub struct State;
impl<T> Trait<T> for crate::State
where
    T: Send,
{
    fn new() { let _ = env::var(BRAND.env.proxy_verbose); }
}
impl<'a> Other for &'a Wrapper { fn new() {} }
fn returns() -> impl Iterator<Item = u8> { fn new() {} }
#[cfg(unix)]
fn variant() { let _ = "unix"; }
#[cfg(windows)]
fn variant() { let _ = "windows"; }
mod active { #[cfg(unix)] fn twin() {} }
mod legacy { #[cfg(unix)] fn twin() {} }
#[doc = "#[cfg(unix)]"]
fn documented() {}
#[doc = "#[cfg(windows)]"]
fn documented() {}
fn caller() { helper(1); b::scoped(); }
fn helper(_: u8) { let _ = env::var(BRAND.env.home); }
fn stray() { other::scoped(); }
fn message() { let _ = format!("{x}", x = BRAND.env.home); }
fn uses_message() { message(); }
fn generic_fn<T>(_: T) {}
fn generic_fn_extra<T>(_: T) {}
mod gen_a { #[cfg(unix)] fn generic_twin<T>(_: T) {} }
mod gen_b { #[cfg(unix)] fn generic_twin<T>(_: T) {} }
"##,
        ),
        (
            "b.rs",
            "fn new() {}\nfn scoped() { let _ = env::var(BRAND.env.install_dir); }\nfn layout() {}\n",
        ),
        ("m/mod.rs", "#[cfg(test)]\nmod tests;\npub(crate) mod plan;\n"),
        ("b/tests/fixtures.rs", "fn fixture_only() {}\n"),
        ("m/plan.rs", "pub(crate) fn plan() {}\n"),
        ("m/tests.rs", "fn plan() {}\nfn in_tests() {}\n"),
        (
            "brand_test.rs",
            "mod inner;\nfn layout() { let _ = env::var(BRAND.env.home); }\n",
        ),
        ("brand_test/inner.rs", "fn deep_in_tests() {}\n"),
        (
            "desktop/claude.rs",
            "pub(crate) fn run() { let _ = env::var(BRAND.env.claude_desktop_allow_untested); }\n",
        ),
    ]
    .into_iter()
    .map(|(file, text)| (file.to_string(), text.to_string()))
    .collect::<BTreeMap<_, _>>();
    let kernel = raw
        .iter()
        .map(|(file, text)| (file.clone(), production_text(text, "rs")))
        .collect();
    let sources = ProductionSources::from_parts(kernel, BTreeMap::new(), &raw);
    let found = |key: &str| {
        sources
            .unique_kernel_function(key)
            .map(|(file, bodies)| (file, bodies.len()))
    };
    assert_eq!(found("State::new"), Ok(("a.rs", 1)));
    assert_eq!(found("Wrapper::new"), Ok(("a.rs", 1)));
    assert_eq!(found("b::new"), Ok(("b.rs", 1)));
    assert!(found("new").is_err());
    assert_eq!(found("layout"), Ok(("b.rs", 1)));
    assert_eq!(found("plan"), Ok(("m/plan.rs", 1)));
    assert_eq!(found("claude_desktop::run"), Ok(("desktop/claude.rs", 1)));
    assert_eq!(found("variant"), Ok(("a.rs", 2)));
    assert_eq!(found("generic_fn"), Ok(("a.rs", 1)));
    assert_eq!(found("generic_fn_extra"), Ok(("a.rs", 1)));
    for missing in ["in_tests", "deep_in_tests", "fixture_only", "claude::run"] {
        assert!(found(missing).is_err(), "{missing}");
    }
    for ambiguous in ["twin", "documented", "generic_twin"] {
        assert!(found(ambiguous).is_err(), "{ambiguous}");
    }
    assert!(sources.function_contains("caller", &["env::var(BRAND.env.home)"]));
    assert!(sources.function_contains("caller", &["env::var(BRAND.env.install_dir)"]));
    assert!(!sources.function_contains("stray", &["env::var(BRAND.env.install_dir)"]));
    assert!(!sources.function_contains("uses_message", &["env::var(BRAND.env.home)"]));
    assert!(Function("State::new").contains(&sources, "env::var(BRAND.env.proxy_verbose)"));
    assert!(!Function("Wrapper::new").contains(&sources, "env::var(BRAND.env.proxy_verbose)"));
    assert!(!Kernel.contains(&sources, "env::var(BRAND.env.home) ; fn deep"));
    // Code whitespace collapses; literal bytes do not.
    assert_eq!(
        comparable("x.rs", "f(\n    ' ',  \"a  b\")"),
        "f( ' ', \"a  b\")"
    );
    assert_ne!(
        comparable("x.rs", "f('\u{3000}')"),
        comparable("x.rs", "f(' ')")
    );
    assert_eq!(comparable("x.ps1", "a  b"), "a  b");
}

/// Contract literals that are only reachable through inline code today.
/// Each must be present in the kernel's production sources (any file:
/// moving code between kernel files is a refactor, not a contract change)
/// A literal one consumer must hold (the start side and the uninstall
/// discovery of a service name write the same text) is pinned to that
/// consumer's function instead (see `Home::Function`). SAIAI's own values
/// stay in the named SAIAI program file. Whitespace outside literals
/// compares as one space (see `comparable`), so re-indented code still
/// matches. Each entry must stay until a refactor replaces it with a
/// behavioral test of the same value.
#[test]
fn inline_contract_literals_are_present() {
    let sources = ProductionSources::read();
    for (home, needle) in [
        // Self-update channel below the configured Gateway base URL, and the
        // version prefix an update candidate must print.
        (
            Kernel,
            "UpdateSource::GatewayChannel { channel_path } => {\n            let (cfg, config_dir) = match &root_config {\n                Some(path) => (\n                    read_app_config_at_if_present(path)?\n                        .with_context(|| format!(\"{} is missing\", path.display()))?,\n                    match path.parent() {\n                        Some(parent) => parent.to_path_buf(),\n                        None => app_config_dir()?,\n                    },\n                ),\n                None => (read_app_config()?, app_config_dir()?),\n            };\n            let update_base_url = gateway_update_base_url(&cfg, &config_dir)?;\n            let asset = current_platform_asset_name()?;\n            let (manifest_url, url) = gateway_update_urls(channel_path, &update_base_url, &asset);",
        ),
        // AITP 0.3: `root_config` is only `Some` for a root that switched to
        // the single service; with one service per environment
        // `update_service_state` is `None` and the config read is as before
        // (the binding inside `run_update`:
        // `update_paths_take_no_single_root_with_one_service_per_environment`).
        (
            Function("service_ops::update_service_state"),
            "if !single() {\n        return Ok(None);\n    }",
        ),
        (Kernel, "\"{base}/{channel}/manifest.json\""),
        (Kernel, "\"{base}/{channel}/{asset}\""),
        (
            Kernel,
            "!candidate_version\n        .trim_start()\n        .strip_prefix(BRAND.binary_name)\n        .is_some_and(|rest| rest.starts_with(' '))",
        ),
        // The Windows uninstall retry hint names the brand's setup command.
        (
            Kernel,
            "match BRAND.update.windows_setup_command {\n            Some(setup) => format!(",
        ),
        // Service identities: the start side and the uninstall discovery
        // (`plan_services` has one variant per platform).
        (
            Function("environment_scope::service_name"),
            "\"{}{}.service\", BRAND.service.systemd_unit_prefix,",
        ),
        (
            Function("environment_scope::launchd_label"),
            "\"{}{}\", BRAND.service.launchd_label,",
        ),
        (
            Function("uninstall::plan_services"),
            "\"{}{}.service\", BRAND.service.systemd_unit_prefix,",
        ),
        (
            Function("uninstall::plan_services"),
            "is_service_file_name(&name, BRAND.service.systemd_unit_prefix, \".service\")",
        ),
        (
            Function("uninstall::plan_services"),
            "\"{}{}\", BRAND.service.launchd_label,",
        ),
        (
            Function("uninstall::plan_services"),
            "is_service_file_name(&name, BRAND.service.launchd_label, \".plist\")",
        ),
        // Windows: stale CAs are recognized by organization.
        (Kernel, "O=@@CA_ORG@@(,|$)"),
        // Windows per-user install directory known to uninstall.
        (
            Kernel,
            ".join(BRAND.windows_app_dir_name)\n                    .join(\"bin\")",
        ),
        (
            Kernel,
            ".join(format!(\"AppData/Local/{}/bin\", BRAND.windows_app_dir_name))",
        ),
        // Windows Desktop runtime directory: produced by the observer script,
        // consumed by the launcher, removed by uninstall.
        (
            Kernel,
            "runtime_directory=Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) '@@APP_DIR@@\\desktop-runtime'",
        ),
        (Kernel, "pub runtime_directory: String,"),
        (Kernel, "PathBuf::from(&initial.runtime_directory)"),
        (
            Kernel,
            ".join(BRAND.windows_app_dir_name)\n            .join(\"desktop-runtime\")",
        ),
        // The installer's "binary replaced" flag is read here.
        (
            Kernel,
            "binary_changed_during_initialization(env::var(BRAND.env.binary_updated)",
        ),
        // Desktop synthetic identity returned by the local sidecars: the email
        // and the synthetic ids derived from the brand's prefix.
        (
            Kernel,
            "const DESKTOP_EMAIL: crate::brand::BrandValue<&'static str> =\n    crate::brand::BrandValue(|brand| brand.placeholders.desktop_email);",
        ),
        (Kernel, "\"userID\":\"@@ID@@-proxy-user\""),
        (Kernel, "\"stableID\":\"@@ID@@-proxy\""),
        (
            Kernel,
            "DESKTOP_STATSIG_LOCAL_TEMPLATE.replace(\"@@ID@@\", brand.placeholders.synthetic_id_prefix)",
        ),
        // The restored-preference marker: the forwarder writes the header the
        // Native Chat capability names, and SAIAI names its brand header.
        (Kernel, "headers.insert(restored_header, \"1\".parse()?);"),
        (
            Program("gateway_saiai.rs"),
            "preference_restored_header: CHAT_PREFERENCE_RESTORED_HEADER,",
        ),
        (
            Program("gateway_saiai.rs"),
            "updates_path: CHAT_UPDATES_PATH,",
        ),
        (
            Program("gateway_saiai.rs"),
            "rejected_device_proofs: &[\"saiai-local-proxy\"],",
        ),
        // Atomic temporary files that uninstall recognizes.
        (
            Kernel,
            "\".{name}.{}-{}-{}\",\n        BRAND.config.temp_file_infix,",
        ),
    ] {
        assert!(
            home.contains(&sources, needle),
            "SAIAI contract literal disappeared from {home:?}: {needle}"
        );
    }
}

/// Each brand-owned environment variable field is read somewhere in the
/// kernel's production sources and nowhere on the SAIAI program side (the
/// kernel owns the variables; SAIAI only supplies their names through
/// `Brand`). Which kernel file reads it is not pinned: moving code between
/// kernel files is a refactor. The names themselves are frozen by
/// `saiai_environment_variable_inventory_is_frozen`, and the error-prone
/// call sites are pinned per function in
/// `brand_environment_call_sites_are_pinned`.
#[test]
fn brand_environment_fields_are_used_by_the_kernel() {
    let sources = ProductionSources::read();
    for field in [
        "BRAND.env.home",
        "BRAND.env.install_dir",
        "BRAND.env.skip_start",
        "BRAND.env.binary_updated",
        "BRAND.env.upstream_proxy",
        "BRAND.env.chatgpt_timezone",
        "BRAND.env.chatgpt_bin",
        "BRAND.env.desktop_bin",
        "BRAND.env.chatgpt_chat_passthrough",
        "BRAND.env.desktop_browser_use",
        "BRAND.env.openai_trace",
        "BRAND.env.openai_trace_path",
        "BRAND.env.proxy_verbose",
        "BRAND.env.claude_desktop_allow_untested",
    ] {
        // A field is read as `BRAND.env.x` or, in a lazily resolved
        // constant, as `BrandValue(|brand| brand.env.x)`.
        let lazy = field.replacen("BRAND.", "|brand| brand.", 1);
        // `BRAND.env.openai_trace` is a prefix of `…_trace_path`.
        let reads = |text: &str| {
            [field, lazy.as_str()].into_iter().any(|needle| {
                text.match_indices(needle).any(|(index, _)| {
                    !text[index + needle.len()..]
                        .starts_with(|ch: char| ch.is_ascii_alphanumeric() || ch == '_')
                })
            })
        };
        assert!(
            sources.kernel.values().any(|text| reads(text)),
            "no kernel production source reads {field}"
        );
        let program = sources
            .program
            .iter()
            .filter(|(_, text)| reads(text))
            .map(|(file, _)| file.as_str())
            .collect::<Vec<_>>();
        assert!(
            program.is_empty(),
            "the SAIAI program reads the kernel-owned {field}: {program:?}"
        );
    }
}

/// Call sites where the wrong brand field (or none) would silently change
/// which variable a user, installer or child process sees.
///
/// Each entry names a function, not a file: `name` for a function defined
/// once in the kernel's production sources (`#[cfg(...)]` variants of it
/// in one block count as one; the needle may be in any variant), or
/// `Owner::name` for one in an `impl Owner` block or the module `Owner`
/// (see `ProductionSources::kernel_functions`). A missing or ambiguous name
/// fails. One of the entry's needles (each a complete read or call
/// expression) must be in that function's body or, after an
/// extract-function refactor, in a function it calls directly (see
/// `function_contains`). So code may move between files and into helpers;
/// the brand field each call site reads is still pinned.
/// AITP 0.3's `update` (and its Windows helper) take a single-service root
/// only from `service_ops::update_service_state()`, which is `None` with
/// one service per environment (pinned in
/// `inline_contract_literals_are_present`). Each binding is checked in the
/// function's own body (not in a callee): `single` is assigned once, from
/// that call; `root_config` is `None` without it (the Gateway channel then
/// reads `read_app_config()` as before); the root handed to
/// `finalize_update_in` is that same `single`; there, no root selects
/// `WindowsRefresh::Restart` (the 0.2.1 helper bytes) and this
/// environment's directory as the helper's home.
#[test]
fn update_paths_take_no_single_root_with_one_service_per_environment() {
    let sources = ProductionSources::read();
    let body_with = |function: &str, needles: &[&str], once: &[&str], never: &[&str]| {
        let (file, bodies) = sources
            .unique_kernel_function(function)
            .unwrap_or_else(|error| panic!("{error}"));
        let found = bodies.iter().any(|body| {
            let body = comparable(file, body);
            needles
                .iter()
                .all(|needle| body.contains(&comparable(file, needle)))
                && once
                    .iter()
                    .all(|needle| body.matches(&comparable(file, needle)).count() == 1)
                && never
                    .iter()
                    .all(|needle| !body.contains(&comparable(file, needle)))
        });
        assert!(
            found,
            "fn {function}: no body contains all of {needles:?}, {once:?} exactly once and none of {never:?}"
        );
    };
    body_with(
        "run_update",
        &[
            "let single = service_ops::update_service_state()?;",
            "let root_config = match &single {",
            "Some(root.join(CONFIG_FILENAME.get()))\n        }\n        None => None,\n    };\n    let (origin, asset) = match &BRAND.update.source {",
            "None => (read_app_config()?, app_config_dir()?),",
            "finalize_update_in(\n        &current_exe,\n        &candidate_path,\n        &backup_path,\n        service_was_active,\n        &sha256_hex(&bytes),\n        update_lock.as_mut(),\n        single.as_ref().map(|(root, _)| root.as_path()),\n    )?;",
        ],
        // The only assignments are the `let`s themselves (no `mut`, no
        // later reassignment or shadowing).
        &[
            "let single",
            "single =",
            "let root_config",
            "root_config =",
            "finalize_update_in(",
        ],
        &["let mut single", "let mut root_config"],
    );
    body_with(
        "finalize_update_in",
        &[
            "if single_root.is_some() {\n            WindowsRefresh::Single\n        } else {\n            WindowsRefresh::Restart\n        },",
            "let helper_home = match single_root {\n        Some(root) => root.to_path_buf(),\n        None => app_config_dir()?,\n    };",
        ],
        &[
            "let helper_home",
            "helper_home =",
            "WindowsRefresh::Restart",
        ],
        &["let single_root", "single_root =", "let mut helper_home"],
    );
}

#[test]
fn brand_environment_call_sites_are_pinned() {
    let sources = ProductionSources::read();
    let entries: &[(&str, &[&str])] = &[
        // Desktop executable overrides: `DESKTOP_BIN` wins over `CHATGPT_BIN`
        // on macOS and Windows; Linux only honors `CHATGPT_BIN`.
        (
            "resolve_macos_desktop_override",
            &["for variable in [BRAND.env.desktop_bin, BRAND.env.chatgpt_bin] {"],
        ),
        (
            "resolve_windows_desktop_override",
            &["for variable in [BRAND.env.desktop_bin, BRAND.env.chatgpt_bin] {"],
        ),
        ("run_linux_desktop", &["env::var_os(BRAND.env.chatgpt_bin)"]),
        // Every service/helper child is pinned to the resolved home (passed
        // by reference, or by value to an extracted command helper).
        // AITP 0.3: the Windows helper's home is `helper_home`, which is
        // `app_config_dir()?` unless a single-service root is passed (see
        // `update_paths_take_no_single_root_with_one_service_per_environment`).
        (
            "finalize_update_in",
            &[".env(BRAND.env.home, &helper_home)"],
        ),
        (
            "start_linux_background_proxy",
            &[
                ".env(BRAND.env.home, &app_home)",
                ".env(BRAND.env.home, app_home)",
            ],
        ),
        (
            "start_windows_background_proxy",
            &[
                ".env(BRAND.env.home, &app_home)",
                ".env(BRAND.env.home, app_home)",
            ],
        ),
        ("app_config_dir", &["env_dir_override(BRAND.env.home)"]),
        // `layout` is also a function name in AITP 0.3's `service_migration`
        // and `ui` modules.
        (
            "environment_scope::layout",
            &["override_dir(BRAND.env.home)?"],
        ),
        ("discover_layout", &["env_dir_override(BRAND.env.home)"]),
        (
            "discover_layout",
            &["env_dir_override(BRAND.env.install_dir)"],
        ),
        (
            "desktop_account_id_fallback",
            &["env::var_os(BRAND.env.home)"],
        ),
        // Timezone opt-in: read once, never leaked to Desktop children.
        (
            "resolve_chatgpt_timezone",
            &["env::var_os(CHATGPT_TIMEZONE_ENV.get())"],
        ),
        (
            "run_windows_packaged_desktop",
            &["env::var_os(CHATGPT_TIMEZONE_ENV.get()).is_some()"],
        ),
        (
            "run_linux_desktop",
            &["command.env_remove(CHATGPT_TIMEZONE_ENV.get());"],
        ),
        (
            "run_macos_desktop",
            &["command.env_remove(CHATGPT_TIMEZONE_ENV.get());"],
        ),
        (
            "run_windows_desktop",
            &["command.env_remove(CHATGPT_TIMEZONE_ENV.get());"],
        ),
        // Installer hand-off and configure-only switch.
        (
            "start_managed_service_after_initialization",
            &["env::var(BRAND.env.skip_start)"],
        ),
        (
            "start_managed_service_after_initialization",
            &["env::var(BRAND.env.binary_updated)"],
        ),
        (
            "after_initialization",
            &["std::env::var(crate::brand::BRAND.env.skip_start)"],
        ),
        // Local proxy switches. AITP 0.5+: production `run_with_profiles`
        // calls `State::build_with_agy_grok_and_system` directly with
        // `managed = None` (one service per environment); `State::new`,
        // `State::build`, and `State::build_with_agy` are test/compat wrappers.
        (
            "run_with_profiles",
            &[
                "State::build_with_agy_grok_and_system( cfg, env, None, &extra_listens, agy_init, grok_init, track_system, )?",
            ],
        ),
        (
            "State::build_with_agy_grok_and_system",
            &["env::var(CHATGPT_CHAT_PASSTHROUGH_ENV.get())"],
        ),
        (
            "State::build_with_agy_grok_and_system",
            &["env::var(DESKTOP_BROWSER_USE_ENV.get())"],
        ),
        (
            "State::build_with_agy_grok_and_system",
            &["env::var(BRAND.env.proxy_verbose)"],
        ),
        (
            "State::build_with_agy_grok_and_system",
            &["None => (OpenAITrace::from_env()?, None),"],
        ),
        (
            "OpenAITrace::from_env",
            &["env::var(BRAND.env.openai_trace)"],
        ),
        (
            "OpenAITrace::from_env",
            &["env::var(BRAND.env.openai_trace_path)"],
        ),
        // AITP 0.3: `UpstreamProxy::new` is `new_with` (which reads the
        // variable) without the single service's listener set.
        (
            "UpstreamProxy::new",
            &["Self::new_with(setting, listen.into(), prewarm, None)"],
        ),
        (
            "UpstreamProxy::new_with",
            &["std::env::var(UPSTREAM_PROXY_ENV.get())"],
        ),
        (
            "claude_desktop::run",
            &["std::env::var(crate::brand::BRAND.env.claude_desktop_allow_untested)"],
        ),
    ];
    for (function, needles) in entries {
        assert!(
            sources.function_contains(function, needles),
            "fn {function} no longer contains {needles:?}, nor does a function it calls directly"
        );
    }
    // The aliases those call sites use still name the brand fields, each
    // defined once in the kernel (so the call sites cannot read another
    // definition of the same name).
    for needle in [
        "const CHATGPT_TIMEZONE_ENV: BrandValue<&'static str> =\n    BrandValue(|brand| brand.env.chatgpt_timezone);",
        // Raised only for a non-UTF-8 environment value; frozen by source.
        ".with_context(|| format!(\"{CHATGPT_TIMEZONE_ENV} must be valid UTF-8\"))?",
        "const CHATGPT_CHAT_PASSTHROUGH_ENV: crate::brand::BrandValue<&'static str> =\n    crate::brand::BrandValue(|brand| brand.env.chatgpt_chat_passthrough);",
        "const DESKTOP_BROWSER_USE_ENV: crate::brand::BrandValue<&'static str> =\n    crate::brand::BrandValue(|brand| brand.env.desktop_browser_use);",
        "pub(crate) const UPSTREAM_PROXY_ENV: crate::brand::BrandValue<&'static str> =\n    crate::brand::BrandValue(|brand| brand.env.upstream_proxy);",
    ] {
        assert!(Kernel.contains(&sources, needle), "kernel: {needle}");
        if let Some((_, rest)) = needle.split_once("const ") {
            let name = &rest[..rest.find(':').unwrap()];
            // Raw kernel sources (test code included: stricter, and every
            // file lexes as written).
            let definitions = kernel_tree()
                .0
                .iter()
                .filter(|file| file.extension().is_some_and(|extension| extension == "rs"))
                .map(|file| const_definitions(&fs::read_to_string(file).unwrap(), name))
                .sum::<usize>();
            assert_eq!(definitions, 1, "kernel definitions of {name}");
        }
    }
}

/// The library never reports its own package metadata as the program's: a
/// distribution binary (the SAIAI `main.rs`, the kernel's AITP entry
/// `bin/aitp/main.rs`) supplies the release facts through `RuntimeContext`.
#[test]
fn library_takes_release_facts_from_the_entry_point() {
    let sources = cli_sources();
    for (file, text) in &sources {
        // `env!`/`option_env!` with an ordinary string literal naming any
        // `CARGO_*` variable, with or without whitespace or line breaks.
        // Raw strings (`env!(r"CARGO_…")`) and `concat!`-built names are
        // not detected.
        let compact = text.split_whitespace().collect::<String>();
        if !matches!(file.as_str(), "main.rs" | "bin/aitp/main.rs") {
            assert!(
                !compact.contains("env!(\"CARGO_"),
                "{file} reads compile-time Cargo metadata"
            );
        }
    }
    let entry = &sources["main.rs"];
    assert!(
        entry.contains(
            "proxy_cli::run(\n        &brand_saiai::SAIAI_BRAND,\n        proxy_cli::RuntimeContext {"
        ),
        "{entry}"
    );
    assert!(
        entry.contains("version: env!(\"CARGO_PKG_VERSION\"),"),
        "{entry}"
    );
}

/// Blocks naming the SAIAI brand directly from kernel sources: only the
/// SAIAI program's own sources spell these names. A textual check; the
/// package boundary itself is enforced by the compiler.
#[test]
fn only_the_program_names_the_saiai_brand() {
    let sources = cli_sources();
    let kernel = kernel_files();
    for (file, text) in &sources {
        if !kernel.contains(file) {
            continue;
        }
        for name in ["brand_saiai", "SAIAI_BRAND"] {
            assert!(!text.contains(name), "{file} names {name}");
        }
    }
    assert!(sources["main.rs"].contains("use saiai::{brand_saiai, gateway_saiai};"));
    assert!(sources["distribution.rs"].contains("pub mod brand_saiai;"));
}

/// Identifier (not a field access or field declaration) of the client proof
/// protocol or the SAIAI extension used on `line`, if any.
fn protocol_reference(line: &str) -> Option<&'static str> {
    let ident = |ch: char| ch.is_ascii_alphanumeric() || ch == '_';
    for name in [
        "client_proof",
        "ClientProof",
        "gateway_saiai",
        "SAIAI_GATEWAY",
    ] {
        for (index, _) in line.match_indices(name) {
            let before = &line[..index];
            let after = &line[index + name.len()..];
            if before.ends_with(ident) || after.starts_with(ident) {
                continue;
            }
            // `brand.client_proof.header` and `client_proof: ClientProofNames`
            // are brand data, not the protocol module.
            if before.ends_with('.') || (after.starts_with(':') && !after.starts_with("::")) {
                continue;
            }
            return Some(name);
        }
    }
    None
}

#[test]
fn protocol_reference_scanner_sees_paths_imports_and_types() {
    for line in [
        "crate::client_proof::wire_target(&url)",
        "use crate::client_proof::{self, ClientProof};",
        "let proof: Arc<ClientProof> = todo!();",
        "&proxy_cli::gateway_saiai::SAIAI_GATEWAY",
        "client_proof::HEADER_NAME",
    ] {
        assert!(protocol_reference(line).is_some(), "{line}");
    }
    for line in [
        "BRAND.client_proof.key_filename,",
        "pub client_proof: ClientProofNames,",
        "client_proof: ClientProofNames {",
        "BrandValue(|brand| brand.client_proof.header)",
    ] {
        assert_eq!(protocol_reference(line), None, "{line}");
    }
}

/// The SAIAI program injects the SAIAI Gateway extension; library sources
/// other than the extension itself never use the client proof protocol.
/// A textual check of direct references, not a dependency-graph proof.
#[test]
fn only_the_extension_side_uses_the_client_proof_protocol() {
    let sources = cli_sources();
    assert!(
        sources["main.rs"].contains("gateway: &gateway_saiai::SAIAI_GATEWAY,"),
        "the saiai program must inject the SAIAI Gateway extension"
    );
    let kernel = kernel_files();
    for (file, text) in &sources {
        if !kernel.contains(file) {
            continue;
        }
        for line in text.lines() {
            let trimmed = line.trim();
            if let Some(name) = protocol_reference(trimmed) {
                panic!("{file} uses {name}: {trimmed}");
            }
        }
    }
}

/// Every file below `kernel/`, recursively, and every symbolic link found
/// there (not followed). A local build directory `kernel/target` and the
/// submodule's git metadata (`kernel/.git`, a file or a directory, which
/// names this checkout's path) are skipped.
fn kernel_tree() -> (Vec<std::path::PathBuf>, Vec<std::path::PathBuf>) {
    file_tree(&Path::new(env!("CARGO_MANIFEST_DIR")).join("kernel"))
}

/// [`kernel_tree`] of the directory `root`.
fn file_tree(root: &Path) -> (Vec<std::path::PathBuf>, Vec<std::path::PathBuf>) {
    fn walk(
        dir: &Path,
        top: bool,
        files: &mut Vec<std::path::PathBuf>,
        links: &mut Vec<std::path::PathBuf>,
    ) {
        for entry in fs::read_dir(dir).unwrap() {
            let path = entry.unwrap().path();
            if top && path.file_name().is_some_and(|name| name == ".git") {
                continue;
            }
            let kind = fs::symlink_metadata(&path).unwrap().file_type();
            if kind.is_symlink() {
                links.push(path);
            } else if kind.is_dir() {
                if !(top && path.file_name().is_some_and(|name| name == "target")) {
                    walk(&path, false, files, links);
                }
            } else {
                files.push(path);
            }
        }
    }
    let (mut files, mut links) = (Vec::new(), Vec::new());
    walk(root, true, &mut files, &mut links);
    files.sort();
    (files, links)
}

/// Registered exceptions to the kernel's SAIAI-free rule:
/// `(path below kernel/, whitespace-collapsed line)`, each with its reason.
/// Empty: the kernel is distribution-neutral.
const KERNEL_SAIAI_EXCEPTIONS: &[(&str, &str)] = &[];

/// No file below `kernel/` (code, tests, comments, scripts, manifest) spells
/// `saiai` in any case: the directory can stand alone as a public
/// repository, and every SAIAI value reaches the kernel through the brand
/// and Gateway extension the program passes in.
///
/// Hidden files are scanned like any other: they ship with the directory.
/// `kernel/` is a git submodule: only its git metadata (the top-level
/// `.git` file or directory) is skipped, never hidden files in general.
#[test]
fn the_kernel_directory_never_names_saiai() {
    let kernel = Path::new(env!("CARGO_MANIFEST_DIR")).join("kernel");
    let (files, _) = kernel_tree();
    assert!(files.iter().any(|file| file.ends_with("Cargo.toml")));
    assert!(files.iter().any(|file| file.ends_with("lib.rs")));
    let mut found = Vec::new();
    for file in &files {
        let relative = file
            .strip_prefix(&kernel)
            .unwrap()
            .to_string_lossy()
            .replace('\\', "/");
        let bytes = fs::read(file).unwrap();
        if relative.to_ascii_lowercase().contains("saiai") {
            found.push(format!("{relative}\t(file name)"));
        }
        for line in String::from_utf8_lossy(&bytes).lines() {
            if !line.to_ascii_lowercase().contains("saiai") {
                continue;
            }
            let line = line.split_whitespace().collect::<Vec<_>>().join(" ");
            if !KERNEL_SAIAI_EXCEPTIONS.contains(&(relative.as_str(), line.as_str())) {
                found.push(format!("{relative}\t{line}"));
            }
        }
    }
    assert!(
        found.is_empty(),
        "kernel/ names SAIAI (read the value from Brand, use the test brand in tests):\n{}",
        found.join("\n")
    );
}

/// `"dir/../name.ext"`: a plain string literal holding a relative path:
/// `/`-separated segments of letters, digits, `_`, `-`, `.`, each `..` or
/// a name that is not only dots, the last one a name. No absolute path,
/// backslash (so no escape), empty or `.` segment. Where it points is
/// checked against the tree (`kernel_reference_target`).
fn relative_path(token: &proc_macro2::TokenTree) -> Option<String> {
    let proc_macro2::TokenTree::Literal(literal) = token else {
        return None;
    };
    let text = literal.to_string();
    let path = text.strip_prefix('"')?.strip_suffix('"')?;
    let name = |segment: &str| {
        !segment.is_empty()
            && !segment.chars().all(|ch| ch == '.')
            && segment
                .chars()
                .all(|ch| ch.is_ascii_alphanumeric() || matches!(ch, '_' | '-' | '.'))
    };
    let plain = path.rsplit('/').next().is_some_and(name)
        && path
            .split('/')
            .all(|segment| segment == ".." || name(segment));
    plain.then(|| path.to_string())
}

/// An identifier's name without a raw `r#` prefix.
/// `const <name>:` definitions in Rust source `text`, read from its tokens
/// (any visibility, at any nesting; comments and string contents are not
/// code). Source that does not lex counts as a definition, so the caller's
/// "exactly one" check fails rather than passes.
fn const_definitions(text: &str, name: &str) -> usize {
    fn count(tokens: &[proc_macro2::TokenTree], name: &str) -> usize {
        let mut found = 0;
        for (index, token) in tokens.iter().enumerate() {
            if is_ident(Some(token), "const")
                && is_ident(tokens.get(index + 1), name)
                && is_punct(tokens.get(index + 2), ':')
            {
                found += 1;
            }
            if let proc_macro2::TokenTree::Group(group) = token {
                found += count(&group.stream().into_iter().collect::<Vec<_>>(), name);
            }
        }
        found
    }
    match text.parse::<proc_macro2::TokenStream>() {
        Ok(stream) => count(&stream.into_iter().collect::<Vec<_>>(), name),
        Err(_) => 2,
    }
}

fn ident_name(ident: &proc_macro2::Ident) -> String {
    let text = ident.to_string();
    text.strip_prefix("r#").unwrap_or(&text).to_string()
}

fn is_ident(token: Option<&proc_macro2::TokenTree>, name: &str) -> bool {
    matches!(token, Some(proc_macro2::TokenTree::Ident(ident)) if ident_name(ident) == name)
}

fn is_punct(token: Option<&proc_macro2::TokenTree>, ch: char) -> bool {
    matches!(token, Some(proc_macro2::TokenTree::Punct(punct)) if punct.as_char() == ch)
}

fn is_group(token: Option<&proc_macro2::TokenTree>, delimiter: proc_macro2::Delimiter) -> bool {
    matches!(token, Some(proc_macro2::TokenTree::Group(group)) if group.delimiter() == delimiter)
}

/// Whether the item starting at `tokens[at]` (outer attributes skipped) is
/// an inline `mod name { ... }`.
fn is_inline_module(tokens: &[proc_macro2::TokenTree], mut at: usize) -> bool {
    use proc_macro2::Delimiter::{Brace, Bracket, Parenthesis};
    while is_punct(tokens.get(at), '#') && is_group(tokens.get(at + 1), Bracket) {
        at += 2;
    }
    if is_ident(tokens.get(at), "pub") {
        at += 1;
        if is_group(tokens.get(at), Parenthesis) {
            at += 1;
        }
    }
    is_ident(tokens.get(at), "mod") && is_group(tokens.get(at + 2), Brace)
}

/// `path = ...` values inside one attribute body (any depth, so
/// `cfg_attr(..., path = ...)` counts). `inline` is whether the attribute
/// annotates an inline module or sits inside one's body (where `path` is
/// relative to the inline module's directory, which this scan does not
/// model).
fn attribute_paths(
    body: proc_macro2::TokenStream,
    inline: bool,
    found: &mut Vec<Result<String, String>>,
) {
    let tokens: Vec<_> = body.into_iter().collect();
    for (index, token) in tokens.iter().enumerate() {
        if let proc_macro2::TokenTree::Group(group) = token {
            attribute_paths(group.stream(), inline, found);
        }
        if is_ident(Some(token), "path") && is_punct(tokens.get(index + 1), '=') {
            let value = tokens.get(index + 2);
            let name = value
                .and_then(relative_path)
                .filter(|name| name.ends_with(".rs") && !inline);
            found.push(name.ok_or_else(|| {
                format!(
                    "path = {}{}",
                    value.map(ToString::to_string).unwrap_or_default(),
                    if inline {
                        " on or inside an inline module"
                    } else {
                        ""
                    }
                )
            }));
        }
    }
}

/// Whether `stream` contains a `$` (a `macro_rules!` metavariable).
fn has_metavariable(stream: proc_macro2::TokenStream) -> bool {
    stream.into_iter().any(|token| match token {
        proc_macro2::TokenTree::Punct(punct) => punct.as_char() == '$',
        proc_macro2::TokenTree::Group(group) => has_metavariable(group.stream()),
        _ => false,
    })
}

/// The kernel's own `macro_rules!` macros, name and exact rules. A macro can
/// take apart the tokens it is given and rebuild them (keep a checked
/// `include_str!` name, swap its argument), which no token scan can follow;
/// a new macro is reviewed and registered here instead.
const KERNEL_MACROS: &[(&str, &str)] = &[
    // AITP 0.3: the `[env=<id>]` tag is set only by the single service's
    // supervisor (`with_log_tag`); with one service per environment the
    // `None` arm prints the 0.2.1 line.
    (
        "eprintln",
        "{ ($($arg:tt)*) => { match crate::local_proxy::generation::log_tag() { Some(tag) => ::std::eprintln!(\"[{}] [env={tag}] {}\", chrono::Utc::now().to_rfc3339(), format_args!($($arg)*)), None => ::std::eprintln!(\"[{}] {}\", chrono::Utc::now().to_rfc3339(), format_args!($($arg)*)), } }; }",
    ),
    // AITP 0.3 (`lib.rs`): `eprintln!` unchanged unless the same tag is set.
    (
        "svc_log",
        "{ ($($arg:tt)*) => { match $crate::local_proxy::generation::log_tag() { Some(tag) => ::std::eprintln!(\"[env={tag}] {}\", format_args!($($arg)*)), None => ::std::eprintln!($($arg)*), } }; }",
    ),
    // AITP #15: `println!` unless `init`/`init-codex --brief` is in effect.
    (
        "say",
        "{ ($($arg:tt)*) => { if !crate::brief_output() { println!($($arg)*); } }; }",
    ),
];

/// `nested`: the tokens are (inside) an inline module's body.
fn token_references(
    tokens: &[proc_macro2::TokenTree],
    nested: bool,
    found: &mut Vec<Result<String, String>>,
) {
    use proc_macro2::Delimiter::{Brace, Bracket};
    for (index, token) in tokens.iter().enumerate() {
        match token {
            proc_macro2::TokenTree::Punct(punct) if punct.as_char() == '#' => {
                let mut at = index + 1;
                if is_punct(tokens.get(at), '!') {
                    at += 1;
                }
                // A `#` that does not start a complete attribute (`# $tokens`,
                // a `#` passed to a macro) or an attribute a macro assembles
                // (`#[$attr]`) could carry a `path` this scan cannot see.
                if !is_group(tokens.get(at), Bracket) {
                    found.push(Err("# without an attribute body".to_string()));
                } else if let Some(proc_macro2::TokenTree::Group(group)) = tokens.get(at)
                    && group.delimiter() == Bracket
                {
                    if has_metavariable(group.stream()) {
                        found.push(Err(format!("#{group} (macro-generated attribute)")));
                    }
                    let inline = nested || is_inline_module(tokens, at + 1);
                    attribute_paths(group.stream(), inline, found);
                }
            }
            proc_macro2::TokenTree::Ident(ident)
                if ident_name(ident) == "macro_rules" && is_punct(tokens.get(index + 1), '!') =>
            {
                let registered = match (tokens.get(index + 2), tokens.get(index + 3)) {
                    (
                        Some(proc_macro2::TokenTree::Ident(name)),
                        Some(proc_macro2::TokenTree::Group(rules)),
                    ) => KERNEL_MACROS.iter().any(|(known, text)| {
                        ident_name(name) == *known
                            && text
                                .parse::<proc_macro2::TokenStream>()
                                .unwrap()
                                .to_string()
                                == proc_macro2::TokenStream::from(proc_macro2::TokenTree::Group(
                                    rules.clone(),
                                ))
                                .to_string()
                    }),
                    _ => false,
                };
                if !registered {
                    found.push(Err(format!(
                        "macro_rules! {} (not registered in KERNEL_MACROS)",
                        tokens
                            .get(index + 2)
                            .map(ToString::to_string)
                            .unwrap_or_default()
                    )));
                }
            }
            // These names may appear only as a direct call (never passed to
            // another macro, aliased or imported, which this scan cannot follow).
            proc_macro2::TokenTree::Ident(ident)
                if ["include", "include_str", "include_bytes"]
                    .contains(&ident_name(ident).as_str()) =>
            {
                let call = is_punct(tokens.get(index + 1), '!');
                let argument = match tokens.get(index + 2) {
                    Some(proc_macro2::TokenTree::Group(group))
                        if call && ident_name(ident) != "include" =>
                    {
                        let inner: Vec<_> = group.stream().into_iter().collect();
                        match inner.as_slice() {
                            [only] => relative_path(only),
                            _ => None,
                        }
                    }
                    _ => None,
                };
                found.push(argument.ok_or_else(|| {
                    format!(
                        "{ident}!{}",
                        tokens
                            .get(index + 2)
                            .map(ToString::to_string)
                            .unwrap_or_default()
                    )
                }));
            }
            _ => {}
        }
        if let proc_macro2::TokenTree::Group(group) = token {
            // A bracket that is not an attribute body may still become one:
            // a macro can keep a `#` and swap the bracket after it. So its
            // `path = ...` follows the attribute rule, and a macro-built
            // bracket (`[$tokens]`) is refused.
            let before = |back: usize| index.checked_sub(back).and_then(|i| tokens.get(i));
            let attribute_body =
                is_punct(before(1), '#') || (is_punct(before(1), '!') && is_punct(before(2), '#'));
            if group.delimiter() == Bracket && !attribute_body {
                if has_metavariable(group.stream()) {
                    found.push(Err(format!("{group} (macro-generated bracket)")));
                }
                let mut paths = Vec::new();
                attribute_paths(group.stream(), nested, &mut paths);
                found.extend(paths);
            }
            let module_body = group.delimiter() == Brace && is_ident(before(2), "mod");
            // Every group, attribute bodies included: function bodies, macro
            // arguments (`format!(.., include_str!(..))`), `#[doc = include_str!(..)]`.
            token_references(
                &group.stream().into_iter().collect::<Vec<_>>(),
                nested || module_body,
                found,
            );
        }
    }
}

/// File references in Rust source `text`, read from its tokens (comments
/// and the contents of string literals are not code): every `include!`,
/// `include_str!` and `include_bytes!` call and every `path = ...` inside an
/// attribute (`#[path]`, `#[cfg_attr(..., path = ...)]`). `Ok(path)` is a
/// plain relative path literal (`relative_path`; a `.rs` file for `path`),
/// still to be resolved against the tree; `Err(form)` is anything else
/// (absolute paths, backslashes and escapes, raw strings, computed or
/// macro-built paths, `include!`, or a `path` on or inside an inline
/// module), which
/// the kernel does not use. Source that does not lex is one `Err`.
fn file_references(text: &str) -> Vec<Result<String, String>> {
    let mut found = Vec::new();
    match text.parse::<proc_macro2::TokenStream>() {
        Ok(stream) => token_references(&stream.into_iter().collect::<Vec<_>>(), false, &mut found),
        Err(error) => found.push(Err(format!("does not lex: {error}"))),
    }
    found
}

/// Where `path`, referenced from the source `file` below `root`, points: a
/// regular file of `files` (the tree's files as canonical paths). The path
/// may name subdirectories and `..`, but is walked component by component
/// from `file`'s directory and refused if any prefix leaves `root`
/// (`../../kernel/x` from `kernel/src` does not build once the directory
/// stands alone), enters the skipped top-level `target` or `.git`, names
/// something missing, a symbolic link or (before the last component) not a
/// directory, or ends on anything but a regular file of the tree. So the
/// result is the same on every platform and in a clean checkout.
fn kernel_reference_target(
    root: &Path,
    files: &BTreeSet<std::path::PathBuf>,
    file: &Path,
    path: &str,
) -> Result<std::path::PathBuf, String> {
    let directory = file.parent().unwrap();
    let mut here = directory
        .strip_prefix(root)
        .unwrap()
        .components()
        .map(|component| component.as_os_str().to_owned())
        .collect::<Vec<_>>();
    let segments = path.split('/').collect::<Vec<_>>();
    let mut metadata = None;
    for (index, segment) in segments.iter().enumerate() {
        if *segment == ".." {
            here.pop()
                .ok_or_else(|| format!("{path:?} leaves the kernel directory"))?;
        } else {
            here.push(segment.into());
            // Case-insensitively: `TARGET` is `target` on Windows and macOS.
            if here.len() == 1
                && ["target", ".git"]
                    .iter()
                    .any(|skipped| segment.eq_ignore_ascii_case(skipped))
            {
                return Err(format!("{path:?} enters the skipped kernel/{segment}"));
            }
        }
        let current = here
            .iter()
            .fold(root.to_path_buf(), |path, part| path.join(part));
        let kind = fs::symlink_metadata(&current)
            .map_err(|error| format!("{path:?} does not resolve to a file: {error}"))?;
        if kind.file_type().is_symlink() {
            return Err(format!("{path:?} passes through a symbolic link"));
        }
        if index + 1 < segments.len() && !kind.is_dir() {
            return Err(format!(
                "{path:?} does not resolve to a file: not a directory"
            ));
        }
        metadata = Some(kind);
    }
    if !metadata.is_some_and(|kind| kind.is_file()) {
        return Err(format!("{path:?} is not a regular file"));
    }
    let target = fs::canonicalize(directory.join(path))
        .map_err(|error| format!("{path:?} does not resolve to a file: {error}"))?;
    if files.contains(&target) {
        Ok(target)
    } else {
        Err(format!(
            "{path:?} resolves to {}, which is not a file of the kernel tree",
            target.display()
        ))
    }
}

/// Every file reference in the Rust sources below `root` (see
/// `file_references`), checked with `kernel_reference_target`: the accepted
/// ones as `file: path` and the refused ones (and every symbolic link) with
/// the reason, file paths relative to `root`.
fn tree_file_references(root: &Path) -> (Vec<String>, Vec<String>) {
    let (files, links) = file_tree(root);
    let relative = |path: &Path| {
        path.strip_prefix(root)
            .unwrap()
            .to_string_lossy()
            .replace('\\', "/")
    };
    let mut refused = links
        .iter()
        .map(|link| format!("{}: symbolic link", relative(link)))
        .collect::<Vec<_>>();
    let canonical = files
        .iter()
        .map(|file| fs::canonicalize(file).unwrap())
        .collect::<BTreeSet<_>>();
    let mut accepted = Vec::new();
    for file in &files {
        if file.extension().is_none_or(|extension| extension != "rs") {
            continue;
        }
        let text = fs::read_to_string(file).unwrap();
        for reference in file_references(&text) {
            match reference.and_then(|path| {
                kernel_reference_target(root, &canonical, file, &path).map(|_| path)
            }) {
                Ok(path) => accepted.push(format!("{}: {path}", relative(file))),
                Err(reason) => refused.push(format!("{}: {reason}", relative(file))),
            }
        }
    }
    (accepted, refused)
}

/// Kernel sources reference only files inside `kernel/`: each
/// `include_str!`/`include_bytes!`/`#[path]` is a plain relative path
/// literal (subdirectories and `..` allowed; no absolute path, backslash,
/// escape, computed or macro-built path, `include!`) that resolves to an
/// existing regular file of `kernel/` without leaving it; `kernel/` holds no
/// symbolic links. So the directory builds and tests on its own, while AITP
/// may arrange its files (assets in subdirectories, shared site files) as it
/// likes.
#[test]
fn kernel_sources_reference_no_file_outside_the_kernel() {
    let kernel = Path::new(env!("CARGO_MANIFEST_DIR")).join("kernel");
    let (accepted, refused) = tree_file_references(&kernel);
    assert!(
        refused.is_empty(),
        "kernel/ references files the kernel does not allow (only plain relative paths to its own files):\n{}",
        refused.join("\n")
    );
    // The kernel embeds its helper scripts with include_str! and its split
    // modules with #[path].
    assert!(!accepted.is_empty());
}

#[test]
fn kernel_file_reference_scanner_sees_every_form() {
    let allowed = r##"
#[path = "y.rs"]
mod y;
#[cfg(test)]
#[path="z_tests.rs"] pub(crate) mod z;
#[path = "sub/w.rs"]
mod w;
const A: &str = include_str!("a.ps1");
const B: &[u8] = include_bytes! ( "b.js" );
fn f() { let _ = format!("{}", include_str!("c.txt")); }
const D: &[u8] = include_bytes!("assets/index.html");
const E: &[u8] = include_bytes!("../../site/public/x.svg");
my_include_str!("ignored");
fn g() { let path = "../ignored"; }
// include_str!("../comment") and #[path = "../comment.rs"]
/* #[path = "../block.rs"] */
const EXAMPLE: &str = r#"#[path = "../../example.rs"]"#;
#[doc = "the path = value"]
mod documented;
"##;
    assert_eq!(
        file_references(allowed),
        vec![
            Ok("y.rs".to_string()),
            Ok("z_tests.rs".to_string()),
            Ok("sub/w.rs".to_string()),
            Ok("a.ps1".to_string()),
            Ok("b.js".to_string()),
            Ok("c.txt".to_string()),
            Ok("assets/index.html".to_string()),
            Ok("../../site/public/x.svg".to_string()),
        ]
    );
    // Plain relative paths in every spelling the compiler accepts are seen
    // (where they point is `kernel_reference_target`'s check).
    for (seen, path) in [
        ("#[path = \"../../src/x.rs\"]\nmod x;", "../../src/x.rs"),
        (
            "#[ path = \"../../outside.rs\"]\nmod x;",
            "../../outside.rs",
        ),
        (
            "#[path/**/= \"../../outside.rs\"]\nmod x;",
            "../../outside.rs",
        ),
        (
            "#[cfg_attr(unix, path = \"../outside.rs\")]\nmod x;",
            "../outside.rs",
        ),
        (
            "#[cfg_attr(test, doc = r#\"\" ]\"#, path = \"../../outside.rs\")]\nmod x;",
            "../../outside.rs",
        ),
        ("#[r#path = \"../outside.rs\"]\nmod x;", "../outside.rs"),
        (
            "const X: &str = include_str ! (\"../../outside.txt\");",
            "../../outside.txt",
        ),
        (
            "const X: &str = include_str/**/!(\"../../outside.txt\");",
            "../../outside.txt",
        ),
        ("const X: &str = include_str!(\"sub/x.txt\");", "sub/x.txt"),
        ("fn f() { g(include_str!(\"../x\")); }", "../x"),
        (
            "#[doc = include_str!(\"../../outside.md\")]\npub struct Example;",
            "../../outside.md",
        ),
        (
            "#[cfg_attr(doc, doc = include_str!(\"../outside.md\"))]\npub struct Example;",
            "../outside.md",
        ),
        (
            "const X: &str = r#include_str!(\"../../../outside.txt\");",
            "../../../outside.txt",
        ),
        ("const X: &[u8] = ::core::include_bytes!(\"../x\");", "../x"),
    ] {
        let references = file_references(seen);
        assert_eq!(references, vec![Ok(path.to_string())], "{seen}");
    }
    for refused in [
        "#[path = \"/abs/outside.rs\"]\nmod x;",
        "const X: &str = include_str!(\"/abs\");",
        "const X: &str = include_str!(\"sub\\\\x.txt\");",
        "const X: &str = include_str!(\"C:/outside.txt\");",
        "const X: &str = include_str!(\"sub//x.txt\");",
        "const X: &str = include_str!(\"./x.txt\");",
        "const X: &str = include_str!(\"sub/\");",
        "#[path = \"fragment.inc\"]\nmod fragment;",
        "#[path = \"x.rs\"]\nmod x { }",
        "#[path = \"x.rs\"]\n#[doc = \"]\"]\nmod x {}",
        "#[path = \"x.rs\"]\npub (crate) mod x {}",
        "#[path = \"..\"]\nmod inner {\n}",
        "mod outer {\n    #[path = \"helper.rs\"]\n    mod helper;\n}",
        "pub(crate) mod outer { fn f() {} #[cfg_attr(unix, path = \"helper.rs\")] mod helper; }",
        "const X: &str = include_str!(\"..\\x2f..\\x2foutside.txt\");",
        "const X: &str = include_str!(r\"outside.txt\");",
        "const X: &[u8] = include_bytes!(concat!(env!(\"OUT_DIR\"), \"/c\"));",
        "include!(\"fragment.rs\");",
        "const X: &str = include_str!(\"..\");",
        "const X: &str = include_str!(\"../..\");",
        "macro_rules! load { ($r:ident, $f:literal) => { $r!($f) }; }\nconst X: &str = load!(include_str, \"../../outside.txt\");",
        "use std::include_str as read;\nconst X: &str = read!(\"../x\");",
        "macro_rules! m { ($a:meta) => { #[$a] mod outside; }; }\nm!(path = \"../../outside.rs\");",
        "macro_rules! m { ($($a:tt)*) => { # $($a)* mod outside; }; }\nm!([path = \"../../outside.rs\"]);",
        "macro_rules! m { ($p:literal) => { #[path = $p] mod outside; }; }\nm!(\"../../outside.rs\");",
        "macro_rules! m { ($($t:tt)*) => { $($t)* }; }\nm!(#[path = \"../outside.rs\"] mod outside;);",
        "macro_rules! m { ($h:tt) => { $h [path = \"../../outside.rs\"] mod outside; }; }\nm!(#);",
        "macro_rules! m { ($h:tt $d:tt) => { $h [path = \"../../outside.rs\"] mod outside; }; }\nm!(#[doc = \"placeholder\"]);",
        "macro_rules! m { ($h:tt $d:tt $p:ident) => { $h [$p = \"../../outside.rs\"] mod outside; }; }\nm!(#[doc = \"x\"] path);",
        "macro_rules! m { ($h:tt $d:tt $b:tt) => { $h $b mod outside; }; }\nm!(#[doc = \"x\"] [path = \"../../outside.rs\"]);",
        "macro_rules! load { ($r:ident ! $d:tt) => { $r!(\"../../outside.txt\") }; }\nconst T: &str = load!(include_str!(\"lib.rs\"));",
        "macro_rules! eprintln { ($($arg:tt)*) => { include_str!($($arg)*) }; }",
        "const X: &str = \"unterminated;",
    ] {
        let references = file_references(refused);
        assert!(
            references.iter().any(Result::is_err),
            "{refused}: {references:?}"
        );
    }
}

/// The whole rule on a scratch tree: plain relative paths to the tree's own
/// files pass, in subdirectories and through `..`; escaping the directory
/// (even to come back in), missing files or directories on the way (also
/// before a `..`), directories, the skipped `target` (also only passed
/// through) and symbolic links do not.
#[test]
fn kernel_file_references_resolve_inside_the_tree() {
    let base = tempfile::tempdir().unwrap();
    let root = base.path().join("kernel");
    for (file, text) in [
        ("../outside.txt", ""),
        ("Cargo.toml", ""),
        ("site/public/x.svg", ""),
        ("src/assets/index.html", ""),
        (
            "src/sub/w.rs",
            "const UP: &str = include_str!(\"../assets/index.html\");",
        ),
        ("target/built.txt", ""),
        (
            "src/lib.rs",
            r#"
#[path = "sub/w.rs"]
mod w;
const A: &[u8] = include_bytes!("assets/index.html");
const B: &[u8] = include_bytes!("../site/public/x.svg");
const C: &str = include_str!("../../outside.txt");
const D: &str = include_str!("../../kernel/src/assets/index.html");
const E: &str = include_str!("../../../../../../../../../../etc/hostname");
const F: &str = include_str!("missing.txt");
const G: &str = include_str!("assets");
const H: &str = include_str!("../target/built.txt");
const I: &str = include_str!("/abs");
const J: &str = include_str!("link.txt");
const K: &str = include_str!("../target/../Cargo.toml");
const L: &str = include_str!("../target/out/kernel/Cargo.toml");
const M: &str = include_str!("lib.rs/../assets/index.html");
const N: &str = include_str!("missing/../assets/index.html");
const O: &str = include_str!("../src/./lib.rs");
const P: &str = include_str!("../TARGET/built.txt");
"#,
        ),
    ] {
        let path = root.join(file);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    }
    #[cfg(unix)]
    {
        std::os::unix::fs::symlink("../../outside.txt", root.join("src/link.txt")).unwrap();
        // Not walked (target is skipped), so only the path walk can see it.
        std::os::unix::fs::symlink("../..", root.join("target/out")).unwrap();
    }
    let (accepted, refused) = tree_file_references(&root);
    assert_eq!(
        accepted,
        [
            "src/lib.rs: sub/w.rs",
            "src/lib.rs: assets/index.html",
            "src/lib.rs: ../site/public/x.svg",
            "src/sub/w.rs: ../assets/index.html",
        ]
    );
    let mut expected = vec![
        "src/lib.rs: \"../../outside.txt\" leaves",
        "src/lib.rs: \"../../kernel/src/assets/index.html\" leaves",
        "src/lib.rs: \"../../../../../../../../../../etc/hostname\" leaves",
        "src/lib.rs: \"missing.txt\" does not resolve",
        "src/lib.rs: \"assets\" is not a regular file",
        "src/lib.rs: \"../target/built.txt\" enters the skipped kernel/target",
        "src/lib.rs: include_str!(\"/abs\")",
        if cfg!(unix) {
            "src/lib.rs: \"link.txt\" passes through a symbolic link"
        } else {
            "src/lib.rs: \"link.txt\" does not resolve"
        },
        "src/lib.rs: \"../target/../Cargo.toml\" enters the skipped kernel/target",
        "src/lib.rs: \"../target/out/kernel/Cargo.toml\" enters the skipped kernel/target",
        "src/lib.rs: \"lib.rs/../assets/index.html\" does not resolve",
        "src/lib.rs: \"missing/../assets/index.html\" does not resolve",
        "src/lib.rs: include_str!(\"../src/./lib.rs\")",
        "src/lib.rs: \"../TARGET/built.txt\" enters the skipped kernel/TARGET",
    ];
    if cfg!(unix) {
        expected.insert(0, "src/link.txt: symbolic link");
    }
    assert_eq!(refused.len(), expected.len(), "{refused:#?}");
    for (found, expected) in refused.iter().zip(expected) {
        assert!(
            found.starts_with(expected),
            "{found:?} is not {expected:?}…"
        );
    }
}

#[test]
fn production_text_drops_test_items_and_keeps_production_code() {
    let source = r##"fn kept_before() {}
#[test]
fn standalone() { let _ = "SAIAI fixture { }"; }
#[tokio::test]
#[ignore]
async fn standalone_async() { if true { } }
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn flavored_async() { let _ = ("SAIAI flavored", [1]); }
const MARKER_IN_TEXT: &str = "#[test] fn not_an_item() {}";
#[test_case(1)]
fn parameterized_kept(value: u8) {}
#[cfg(test)]
mod tests { fn inner() {} }
#[cfg(all(test, feature = "contract"))]
mod contract_tests { fn with_entries() {} }
#[cfg(feature = "contract")]
fn feature_kept() {}
fn kept_after() {}
"##;
    let kept = remove_rust_test_items(source);
    for gone in [
        "standalone",
        "SAIAI fixture",
        "standalone_async",
        "flavored_async",
        "SAIAI flavored",
        "mod tests",
        "contract_tests",
    ] {
        assert!(!kept.contains(gone), "{gone} survived:\n{kept}");
    }
    for present in [
        "fn kept_before() {}",
        r##"const MARKER_IN_TEXT: &str = "#[test] fn not_an_item() {}";"##,
        "#[test_case(1)]\nfn parameterized_kept(value: u8) {}",
        "#[cfg(feature = \"contract\")]\nfn feature_kept() {}",
        "fn kept_after() {}",
    ] {
        assert!(kept.contains(present), "{present} lost:\n{kept}");
    }
}

// ------------------------------------------------------- brand-neutral text

/// Brand placeholders in production format strings, the SAIAI text each one
/// stands for, and the named argument that must bind it in the same call.
const BRAND_TEXT_TOKENS: [(&str, &str, &str); 7] = [
    (
        "{brand_product}",
        "SAIAI",
        "brand_product = BRAND.product_name",
    ),
    (
        "{brand_binary}",
        "saiai",
        "brand_binary = BRAND.binary_name",
    ),
    ("{brand_home}", "SAIAI_HOME", "brand_home = BRAND.env.home"),
    (
        "{brand_skip_start_env}",
        "SAIAI_SKIP_START",
        "brand_skip_start_env = BRAND.env.skip_start",
    ),
    (
        "{brand_desktop_bin_env}",
        "SAIAI_DESKTOP_BIN",
        "brand_desktop_bin_env = BRAND.env.desktop_bin",
    ),
    (
        "{brand_windows_setup}",
        "irm https://api.saiai.top/saiai-cli/setup.ps1 | iex; Invoke-Saiai",
        // Bound to the brand's setup command in `execute_user_path`
        // (pinned in `inline_contract_literals_are_present`).
        "brand_windows_setup = setup",
    ),
    (
        "{brand_allow_untested_env}",
        "SAIAI_CLAUDE_DESKTOP_ALLOW_UNTESTED",
        "brand_allow_untested_env = BRAND.env.claude_desktop_allow_untested",
    ),
];

/// Every production string literal that renders SAIAI text, as
/// `["file", "literal source"]` JSON lines, frozen before the text moved to
/// `Brand`. This is a source contract: a literal whose brand placeholders are
/// put back to the SAIAI values must reproduce one of these exactly, and each
/// placeholder must be bound to its field in its own call. It does not by
/// itself prove the bytes the program prints at run time (format context,
/// argument values); that equivalence rests on the behavior tests and golden
/// outputs elsewhere.
const BRAND_TEXT_GOLDEN: &str = include_str!("data/brand_text_golden.txt");

/// Text that scripts, tests or tools outside this crate parse; each must stay
/// in the frozen set (the consumer is named for the reviewer).
const BRAND_TEXT_CONTRACTS: [(&str, &str, &str); 11] = [
    (
        "lib.rs",
        "\"SAIAI LaunchAgent started.\"",
        "scripts/saiai-cli/test-macos-service.py",
    ),
    (
        "lib.rs",
        "\"SAIAI background proxy started or refreshed.\"",
        "scripts/saiai-cli/test-linux-service.py",
    ),
    (
        "lib.rs",
        "\"SAIAI background proxy stopped.\"",
        "scripts/saiai-cli/test-linux-service.py",
    ),
    (
        "lib.rs",
        "\"SAIAI configured Codex for local-proxy OAuth mode.\"",
        "scripts/saiai-cli/verify-release.py",
    ),
    (
        "lib.rs",
        "\"SAIAI local proxy start skipped (SAIAI_SKIP_START=1).\"",
        "tools/saiai-cli/tests/saiai_brand_contract.rs",
    ),
    (
        "lib.rs",
        "\"Starting ChatGPT Desktop through the SAIAI local proxy.\"",
        "scripts/saiai-cli/test-macos-service.py",
    ),
    (
        "lib.rs",
        "\"Starting OpenAI Desktop through the SAIAI local proxy.\"",
        "scripts/saiai-cli/test-windows-runtime.ps1",
    ),
    (
        "uninstall.rs",
        "\"SAIAI home: {}\"",
        "scripts/saiai-cli/test-setup-wrappers.sh",
    ),
    (
        "uninstall.rs",
        "\"SAIAI uninstall plan\"",
        "scripts/saiai-cli/setup.sh, setup.ps1",
    ),
    (
        "lib.rs",
        "\"SAIAI Desktop scope: Codex only; the official ChatGPT sidebar, ordinary Chat history, and settings are not supported.\"",
        "scripts/saiai-cli/test-macos-service.py",
    ),
    (
        "lib.rs",
        "\"Trusted the SAIAI CA in the current user's NSS database for direct Linux Desktop (no system trust store or dialog).\"",
        "scripts/saiai-cli/test-initialization-scope.py (must not appear)",
    ),
];

/// Top-level arguments of a call between `from` and `end` (the text after
/// its format literal), each with whitespace collapsed. Not a Rust parser:
/// commas inside generics or closure parameters also split; that is enough
/// to find a standalone `name = BRAND.field` argument, the only use.
fn call_arguments(
    text: &str,
    literals: &[std::ops::Range<usize>],
    from: usize,
    end: usize,
) -> Vec<String> {
    let mut arguments = Vec::new();
    let mut current = String::new();
    let mut depth = 0_usize;
    let mut index = from;
    while index < end {
        if let Some(range) = literals.iter().find(|range| range.start == index) {
            current.push_str(&text[range.clone()]);
            index = range.end;
            continue;
        }
        let ch = text[index..].chars().next().unwrap();
        match ch {
            '(' | '[' | '{' => depth += 1,
            ')' | ']' | '}' => depth = depth.saturating_sub(1),
            ',' if depth == 0 => {
                arguments.push(std::mem::take(&mut current));
                index += 1;
                continue;
            }
            _ => {}
        }
        current.push(ch);
        index += ch.len_utf8();
    }
    arguments.push(current);
    arguments
        .iter()
        .map(|argument| argument.split_whitespace().collect::<Vec<_>>().join(" "))
        .filter(|argument| !argument.is_empty())
        .collect()
}

/// End of the call whose arguments start at `from`: the `)` that closes it.
fn enclosing_call_end(text: &str, literals: &[std::ops::Range<usize>], from: usize) -> usize {
    let mut depth = 0_usize;
    let mut index = from;
    while index < text.len() {
        if let Some(range) = literals.iter().find(|range| range.start == index) {
            index = range.end;
            continue;
        }
        match text.as_bytes()[index] {
            b'(' | b'[' | b'{' => depth += 1,
            b')' | b']' | b'}' if depth == 0 => return index,
            b')' | b']' | b'}' => depth -= 1,
            _ => {}
        }
        index += 1;
    }
    text.len()
}

/// Production literals that render SAIAI text, with brand placeholders put
/// back to the SAIAI values (source literals, not run-time output); panics
/// if a placeholder is not bound to its `Brand` field in the same call.
fn rendered_brand_text() -> Vec<(String, String)> {
    let mut rendered = Vec::new();
    let kernel = kernel_files();
    for (file, text) in cli_sources() {
        if !kernel.contains(&file) || !file.ends_with(".rs") {
            continue;
        }
        let literals = rust_literal_ranges(&text);
        for range in &literals {
            let literal = &text[range.clone()];
            let mut restored = literal.to_string();
            let mut bound = None;
            for (token, saiai, binding) in BRAND_TEXT_TOKENS {
                if !literal.contains(token) {
                    continue;
                }
                // A top-level argument exactly `name = BRAND.field`: the
                // value printed is the field itself, nothing derived from it.
                let arguments = bound.get_or_insert_with(|| {
                    let end = enclosing_call_end(&text, &literals, range.end);
                    call_arguments(&text, &literals, range.end, end)
                });
                // `crate::BRAND` (AITP 0.3, `service_migration`) is the same
                // item as `BRAND` (`use brand::BRAND` at the crate root).
                let qualified = binding.replacen("= BRAND.", "= crate::BRAND.", 1);
                assert!(
                    arguments
                        .iter()
                        .any(|argument| argument == binding || *argument == qualified),
                    "{file}: {token} in {literal} is not bound by exactly `{binding}`"
                );
                restored = restored.replace(token, saiai);
            }
            if restored.to_ascii_lowercase().contains("saiai") {
                rendered.push((file.clone(), restored));
            }
        }
    }
    rendered.sort();
    rendered
}

#[test]
fn brand_text_renders_the_frozen_saiai_bytes() {
    // The placeholders stand for these SAIAI values only if the brand has them.
    let brand = &SAIAI_BRAND;
    for (token, saiai, _) in BRAND_TEXT_TOKENS {
        let value = match token {
            "{brand_product}" => brand.product_name,
            "{brand_binary}" => brand.binary_name,
            "{brand_home}" => brand.env.home,
            "{brand_skip_start_env}" => brand.env.skip_start,
            "{brand_desktop_bin_env}" => brand.env.desktop_bin,
            "{brand_windows_setup}" => brand.update.windows_setup_command.unwrap(),
            "{brand_allow_untested_env}" => brand.env.claude_desktop_allow_untested,
            other => panic!("unknown brand placeholder {other}"),
        };
        assert_eq!(value, saiai, "{token}");
    }
    let mut golden: Vec<(String, String)> = BRAND_TEXT_GOLDEN
        .lines()
        .filter(|line| !line.is_empty())
        .map(|line| serde_json::from_str(line).unwrap())
        .collect();
    golden.sort();
    let rendered = rendered_brand_text();
    if rendered != golden {
        let lines: Vec<String> = rendered
            .iter()
            .map(|entry| serde_json::to_string(entry).unwrap())
            .collect();
        panic!(
            "SAIAI text differs from brand_text_golden.txt; rendered now:\n{}",
            lines.join("\n")
        );
    }
    for (file, literal, consumer) in BRAND_TEXT_CONTRACTS {
        assert!(
            golden.contains(&(file.to_string(), literal.to_string())),
            "{file}: {literal} (parsed by {consumer}) is not frozen"
        );
    }
}

#[test]
fn call_arguments_finds_standalone_named_arguments() {
    let text = r#"format!(
        "{brand_product} at {}, {x}",
        f(a, "b, c"),
        brand_product = BRAND.product_name.to_ascii_lowercase(),
        x = [1, 2].len()
    ) + g(brand_binary = BRAND.binary_name)"#;
    let literals = rust_literal_ranges(text);
    let format_literal = literals[0].clone();
    let end = enclosing_call_end(text, &literals, format_literal.end);
    assert_eq!(
        call_arguments(text, &literals, format_literal.end, end),
        [
            r#"f(a, "b, c")"#,
            "brand_product = BRAND.product_name.to_ascii_lowercase()",
            "x = [1, 2].len()",
        ]
    );
}

/// Kernel modules the SAIAI side names through a module path, in `text`
/// (comments and string contents ignored, spacing around `::` allowed):
/// `crate::m`, `super::m`, `$crate::m`, and `m` at the start of an item in a
/// `use crate::{…}` / `use super::{…}` group, for each private module `m`.
fn kernel_module_paths(text: &str, private: &[String]) -> Vec<String> {
    // Blank literals, drop comments, then remove spacing around `::`.
    let mut code = strip_rust_comments(text);
    for range in rust_literal_ranges(&code).into_iter().rev() {
        code.replace_range(range, "\"\"");
    }
    let mut compact = String::new();
    for part in code.split("::") {
        if !compact.is_empty() {
            compact = compact.trim_end().to_string() + "::";
        }
        compact.push_str(if compact.is_empty() {
            part
        } else {
            part.trim_start()
        });
    }
    let ident = |ch: char| ch.is_ascii_alphanumeric() || ch == '_';
    let mut found = Vec::new();
    for root in ["crate::", "super::"] {
        for (index, _) in compact.match_indices(root) {
            let rest = &compact[index + root.len()..];
            let mut heads = Vec::new();
            if let Some(group) = rest.strip_prefix('{') {
                // Only items directly below the root; a nested item belongs
                // to its parent, which is checked here.
                let mut depth = 0;
                let mut start = true;
                for (offset, ch) in group.char_indices() {
                    match ch {
                        '{' => depth += 1,
                        '}' if depth == 0 => break,
                        '}' => depth -= 1,
                        ',' if depth == 0 => start = true,
                        ch if start && depth == 0 && ident(ch) => {
                            heads.push(&group[offset..]);
                            start = false;
                        }
                        ch if !ch.is_whitespace() => start = false,
                        _ => {}
                    }
                }
            } else {
                heads.push(rest);
            }
            for head in heads {
                let name: String = head.chars().take_while(|ch| ident(*ch)).collect();
                if private.contains(&name) {
                    found.push(format!("{root}{name}"));
                }
                // An alias of the root would hide later module paths.
                let next: String = head[name.len()..]
                    .trim_start()
                    .chars()
                    .take_while(|ch| ident(*ch))
                    .collect();
                if name == "self" && next == "as" {
                    found.push(format!("{root}{{self as …}}"));
                }
            }
        }
    }
    // Identifier and punctuation tokens, whatever the spacing.
    let mut words = Vec::new();
    let mut rest = compact.as_str();
    while let Some(ch) = rest.chars().next() {
        let length = if ident(ch) {
            rest.find(|ch: char| !ident(ch)).unwrap_or(rest.len())
        } else {
            ch.len_utf8()
        };
        if !ch.is_whitespace() {
            words.push(&rest[..length]);
        }
        rest = &rest[length..];
    }
    for window in words.windows(3) {
        if matches!(window, ["use" | "crate", "crate" | "super" | "self", "as"]) {
            found.push(format!("{} {} as", window[0], window[1]));
        }
    }
    found
}

#[test]
fn kernel_module_path_scanner_sees_aliases_groups_and_spacing() {
    let private = vec!["gateway".to_string(), "brand".to_string()];
    for text in [
        "use crate::gateway as g;",
        "use crate::gateway;",
        "let x = crate :: gateway :: wire_target(url);",
        "use crate::{gateway::GatewayHttp};",
        "use crate::{ Brand, gateway::{GatewayHttp, StateFile} };",
        "use crate::{\n    GatewayHttp,\n    brand,\n};",
        "$crate::gateway::X",
        "use super::brand::BRAND;",
        "use crate as c;\nc::gateway::X",
        "use crate::{self as c};\nc::gateway::X",
        "use super as parent;",
        "extern crate self as root;",
        "use crate::{self as\n    c};\nc::gateway::X",
        "fn f() {};use crate as c;",
        "use\tcrate\tas\tc;",
    ] {
        assert!(!kernel_module_paths(text, &private).is_empty(), "{text}");
    }
    for text in [
        "use crate::{GatewayHttp, StateFile, write_file_atomically};",
        "crate::GatewayHttp::client_for(&**self, url)",
        "use crate::client_proof::{self, ClientProof};",
        "let text = \"crate::gateway::X\"; // crate::gateway::Y",
        "use super::*;",
        "fn gateway() {}",
        "use crate::{client_proof::{brand}};",
        "use crate::client_proof::{self, ClientProof};",
    ] {
        assert_eq!(
            kernel_module_paths(text, &private),
            Vec::<String>::new(),
            "{text}"
        );
    }
}

/// The SAIAI side reaches the kernel only through the crate root's public
/// items (`crate::X`), never a private kernel module (any spelling), so it
/// can move out of the library unchanged. Tests in these files included.
#[test]
fn saiai_side_uses_only_the_public_kernel_root() {
    // The SAIAI modules and SAIAI-side tests that move with them.
    const SAIAI_SIDE: [&str; 5] = [
        "client_proof",
        "client_proof_saiai_tests",
        "gateway_saiai",
        "brand_saiai",
        "contract_desktop_tests",
    ];
    let package = Path::new(env!("CARGO_MANIFEST_DIR"));
    let root = package.join("src");
    let lib = fs::read_to_string(package.join("kernel/src/lib.rs")).unwrap();
    // Every module lib.rs declares, minus the public ones and the SAIAI side.
    let private: Vec<String> = lib
        .lines()
        .filter_map(|line| line.trim().strip_prefix("mod "))
        .filter_map(|rest| rest.strip_suffix(';'))
        .map(str::to_string)
        .filter(|name| !SAIAI_SIDE.contains(&name.as_str()))
        .collect();
    assert!(private.contains(&"gateway".to_string()), "{private:?}");
    assert!(private.contains(&"local_proxy".to_string()), "{private:?}");
    for module in SAIAI_SIDE {
        let file = format!("{module}.rs");
        let text = fs::read_to_string(root.join(&file)).unwrap();
        let paths = kernel_module_paths(&text, &private);
        assert!(
            paths.is_empty(),
            "{file} reaches into kernel modules: {paths:?}"
        );
    }
}

/// Library constants that carry a brand value read exactly that brand
/// field, on every platform (the SAIAI values of the fields are frozen in
/// `saiai_brand_values_are_frozen`, and the behavior behind several of them
/// by black-box tests that run on one platform only). Includes the client
/// side of the certificate control request, which only the Linux black box
/// reaches.
#[test]
fn brand_value_constants_read_their_brand_field() {
    let sources = cli_sources();
    let bindings: &[(&str, &str, &str, &str)] = &[
        (
            "lib.rs",
            "CONFIG_FILENAME",
            "&'static str",
            "config.filename",
        ),
        ("lib.rs", "CONFIG_VERSION", "u32", "config.version"),
        (
            "lib.rs",
            "CA_FILENAME",
            "&'static str",
            "certificates.ca_cert_filename",
        ),
        (
            "lib.rs",
            "CA_KEY_FILENAME",
            "&'static str",
            "certificates.ca_key_filename",
        ),
        (
            "lib.rs",
            "LOCAL_PROXY_NSS_CERT_NICKNAME",
            "&'static str",
            "certificates.nss_nickname",
        ),
        (
            "lib.rs",
            "CODEX_CERTIFICATE_CONTROL_HOST",
            "&'static str",
            "certificates.control_host",
        ),
        (
            "lib.rs",
            "CODEX_CERTIFICATE_SPKI_HEADER",
            "&'static str",
            "certificates.spki_header",
        ),
        (
            "lib.rs",
            "LINUX_PID_FILENAME",
            "&'static str",
            "service.pid_filename",
        ),
        (
            "lib.rs",
            "LINUX_LOCK_FILENAME",
            "&'static str",
            "service.lock_filename",
        ),
        (
            "lib.rs",
            "WINDOWS_PID_FILENAME",
            "&'static str",
            "service.pid_filename",
        ),
        (
            "lib.rs",
            "SERVICE_LOG_FILENAME",
            "&'static str",
            "service.log_filename",
        ),
        (
            "local_proxy.rs",
            "CERTIFICATE_CONTROL_HOST",
            "&'static str",
            "certificates.control_host",
        ),
        (
            "local_proxy.rs",
            "CERTIFICATE_SPKI_HEADER",
            "&'static str",
            "certificates.spki_header",
        ),
        (
            "claude_desktop.rs",
            "TOKEN_PREFIX",
            "&'static str",
            "placeholders.claude_desktop_token_prefix",
        ),
    ];
    // A textual check of each definition (string contents blanked, so a
    // literal cannot stand in for code); it does not expand macros or
    // resolve names.
    for (file, name, value_type, field) in bindings {
        let mut code = production_text(&sources[*file], "rs");
        for range in rust_literal_ranges(&code).into_iter().rev() {
            code.replace_range(range, "\"\"");
        }
        // Whitespace removed; `crate::brand::` paths and visibility dropped.
        let code = code
            .split_whitespace()
            .collect::<String>()
            .replace("crate::brand::", "")
            .replace("pub(crate)const", "const");
        let compact_type = value_type.split_whitespace().collect::<String>();
        let expected =
            format!("const{name}:BrandValue<{compact_type}>=BrandValue(|brand|brand.{field});");
        assert_eq!(
            code.matches(&format!("const{name}:")).count(),
            1,
            "{file} defines {name} once"
        );
        assert!(
            code.contains(&expected),
            "{file}: {name} must read brand.{field}"
        );
    }
}

#[test]
fn const_definition_counter_reads_tokens() {
    let text = r##"
        const NAME: u8 = 1;
        pub const NAME: u8 = 2;
        pub(crate) const NAME : u8 = 3;
        mod inner { pub   const
            NAME: u8 = 4; }
        const MY_NAME: u8 = 5;
        const NAME_X: u8 = 6;
        // const NAME: u8 = 7;
        const S: &str = "const NAME: u8 = 8;";
    "##;
    assert_eq!(const_definitions(text, "NAME"), 4);
    assert_eq!(const_definitions(text, "MY_NAME"), 1);
    assert_eq!(const_definitions("const NAME: u8 = \"", "NAME"), 2);
}
