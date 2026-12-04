use std::env;
use std::path::PathBuf;

fn main() {
    let home = env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("."));
    let default_prefix = home.join(
        "dev/lapis/build/terminal-probe/reproduce/ghostty/runs/501386a4dca5486fab53e0f19ded56aa/prefix",
    );
    let prefix = env::var_os("LAPIS_GHOSTTY_PREFIX")
        .map(PathBuf::from)
        .unwrap_or(default_prefix);

    let include_dir = prefix.join("include");
    let lib_dir = prefix.join("lib");

    println!("cargo:rerun-if-env-changed=LAPIS_GHOSTTY_PREFIX");
    println!("cargo:rerun-if-changed=src/vt_shim.c");

    assert!(
        include_dir.join("ghostty/vt.h").exists(),
        "libghostty-vt headers not found at {}",
        include_dir.display()
    );
    assert!(
        lib_dir.join("libghostty-vt.a").exists(),
        "libghostty-vt.a not found at {}",
        lib_dir.display()
    );

    cc::Build::new()
        .file("src/vt_shim.c")
        .include(&include_dir)
        .flag_if_supported("-std=c11")
        .compile("lapis_vt_shim");

    // Copy only the static archive into OUT_DIR so macOS ld never prefers the
    // sibling .dylib in prefix/lib (keeps lapisd self-contained with zero rpath deps).
    let out_dir = PathBuf::from(env::var_os("OUT_DIR").expect("OUT_DIR"));
    let dst_archive = out_dir.join("libghostty-vt.a");
    std::fs::copy(lib_dir.join("libghostty-vt.a"), &dst_archive)
        .expect("copy libghostty-vt.a to OUT_DIR");

    println!("cargo:rustc-link-search=native={}", out_dir.display());
    println!("cargo:rustc-link-lib=static=ghostty-vt");
    println!("cargo:rustc-link-lib=c++");
}
