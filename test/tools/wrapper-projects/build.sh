#!/usr/bin/env bash
set -euo pipefail

language="$1"
phase="$2"
cache_dir="$PWD/.build-cache"

case "$language" in
    rust)
        export CARGO_HOME="$cache_dir/cargo"
        export CARGO_TARGET_DIR="$cache_dir/target"
        if [[ "$phase" == cold ]]; then
            cargo build
        else
            cargo build --locked --offline --message-format=json > /tmp/cargo-build.json
            jq -se '[.[] | select(.reason == "compiler-artifact")] |
                length >= 2 and all(.[]; .fresh)' /tmp/cargo-build.json >/dev/null
        fi
        test "$("$CARGO_TARGET_DIR/debug/wrapper_fixture")" = 42
        ;;
    cpp)
        export CCACHE_DIR="$cache_dir/ccache"
        hits_before="$(ccache --print-stats | awk '$1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" {sum += $2} END {print sum + 0}')"
        test ! -e /tmp/wrapper_fixture.o
        ccache c++ -c main.cpp -o /tmp/wrapper_fixture.o
        c++ /tmp/wrapper_fixture.o -o /tmp/wrapper_fixture
        /tmp/wrapper_fixture
        hits_after="$(ccache --print-stats | awk '$1 == "direct_cache_hit" || $1 == "preprocessed_cache_hit" {sum += $2} END {print sum + 0}')"
        if [[ "$phase" == warm ]]; then
            test "$hits_after" -gt "$hits_before"
        fi
        ;;
    python)
        if [[ "$phase" == cold ]]; then
            python -m pip wheel --no-deps --wheel-dir "$cache_dir/wheels" .
        fi
        test ! -e /tmp/wrapper-venv
        python -m venv /tmp/wrapper-venv
        /tmp/wrapper-venv/bin/python -m pip install --no-index --find-links "$cache_dir/wheels" wrapper-fixture
        /tmp/wrapper-venv/bin/python -c 'from wrapper_fixture import value; assert value == 42'
        ;;
    javascript)
        export npm_config_cache="$cache_dir/npm"
        export npm_config_audit=false
        output="$cache_dir/javascript/out/main.js"
        if [[ "$phase" == cold ]]; then
            npm ci
        else
            test ! -e node_modules
            npm ci --offline
            mtime="$(stat -c '%y' "$output")"
        fi
        ./node_modules/.bin/tsc
        test -s "$cache_dir/javascript/tsbuildinfo"
        if [[ "$phase" == warm ]]; then
            test "$(stat -c '%y' "$output")" = "$mtime"
        fi
        node "$output"
        rm -rf node_modules
        ;;
esac
