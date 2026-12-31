fn main() {
    // The prebuilt static ONNX Runtime (CoreML EP) references Apple's `___isPlatformVersionAtLeast`
    // compiler-rt builtin, which Rust's linker invocation (`-nodefaultlibs`) does not pull in.
    // Link the clang runtime archive explicitly. (The SwiftUI app gets it through swiftc's own link.)
    if let Ok(out) = std::process::Command::new("xcrun").args(["clang", "-print-resource-dir"]).output() {
        if out.status.success() {
            let dir = String::from_utf8_lossy(&out.stdout).trim().to_string();
            let lib = format!("{dir}/lib/darwin/libclang_rt.osx.a");
            if std::path::Path::new(&lib).is_file() {
                println!("cargo:rustc-link-arg={lib}");
            }
        }
    }
}
