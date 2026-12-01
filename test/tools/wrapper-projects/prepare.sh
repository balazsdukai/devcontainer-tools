#!/usr/bin/env bash
set -euo pipefail

language="$1"
workspace="$2"
cp "$(dirname "${BASH_SOURCE[0]}")/build.sh" "$workspace/build.sh"
cd "$workspace"

case "$language" in
    rust)
        mkdir src
        cat > Cargo.toml <<'EOF'
[package]
name = "wrapper_fixture"
version = "0.1.0"
edition = "2021"

[dependencies]
itoa = "=1.0.15"
EOF
        cat > src/main.rs <<'EOF'
fn main() {
    println!("{}", itoa::Buffer::new().format(42));
}
EOF
        ;;
    cpp)
        printf 'int main() { return 0; }\n' > main.cpp
        ;;
    python)
        cat > pyproject.toml <<'EOF'
[build-system]
requires = ["setuptools==80.9.0"]
build-backend = "setuptools.build_meta"

[project]
name = "wrapper-fixture"
version = "0.1.0"

[tool.setuptools]
py-modules = ["wrapper_fixture"]
EOF
        printf 'value = 42\n' > wrapper_fixture.py
        ;;
    javascript)
        cat > package.json <<'EOF'
{
  "name": "wrapper-fixture",
  "version": "0.1.0",
  "dependencies": {"is-number": "7.0.0"},
  "devDependencies": {"typescript": "5.9.3"}
}
EOF
        cat > package-lock.json <<'EOF'
{
  "name": "wrapper-fixture",
  "version": "0.1.0",
  "lockfileVersion": 3,
  "packages": {
    "": {
      "name": "wrapper-fixture",
      "version": "0.1.0",
      "dependencies": {"is-number": "7.0.0"},
      "devDependencies": {"typescript": "5.9.3"}
    },
    "node_modules/is-number": {
      "version": "7.0.0",
      "resolved": "https://registry.npmjs.org/is-number/-/is-number-7.0.0.tgz",
      "integrity": "sha512-41Cifkg6e8TylSpdtTpeLVMqvSBEVzTttHvERD741+pnZ8ANv0004MRL43QKPDlK9cGvNp6NZWZUBlbGXYxxng=="
    },
    "node_modules/typescript": {
      "version": "5.9.3",
      "resolved": "https://registry.npmjs.org/typescript/-/typescript-5.9.3.tgz",
      "integrity": "sha512-jl1vZzPDinLr9eUt3J/t7V6FgNEw9QjvBPdysz9KfQDD41fQrC2Y4vKQdiaUpFT4bXlb1RHhLpp8wtm6M5TgSw==",
      "dev": true,
      "bin": {"tsc": "bin/tsc", "tsserver": "bin/tsserver"}
    }
  }
}
EOF
        mkdir src
        printf 'if (!require("is-number")(42)) process.exit(1);\n' > src/main.js
        cat > tsconfig.json <<'EOF'
{
  "compilerOptions": {
    "allowJs": true,
    "incremental": true,
    "rootDir": "src",
    "outDir": ".build-cache/javascript/out",
    "tsBuildInfoFile": ".build-cache/javascript/tsbuildinfo"
  },
  "include": ["src"]
}
EOF
        ;;
esac
