#!/usr/bin/env bash
# Build DiskMosaic, asking a few questions first, then offer to start it.
#
# Usage:  ./build.sh        answer the questions
#         ./build.sh -y     take every default and don't start the app
#
# Works on Linux and macOS, and on Windows in Git Bash or MSYS2.
# See GETTING_STARTED.md for what each choice means.

# Empty arrays are expanded as ${a[@]+"${a[@]}"}, since macOS's bash 3.2
# treats "${a[@]}" of an empty array as unset under set -u.
set -uo pipefail
cd "$(dirname "$0")" || exit 1

assume_defaults=false
case "${1:-}" in
    -y | --yes) assume_defaults=true ;;
    -h | --help)
        sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//'
        exit 0
        ;;
    "") ;;
    *)
        echo "Unknown option: $1 (try --help)" >&2
        exit 2
        ;;
esac
# Without a terminal to answer from, take the defaults.
[ -t 0 ] || assume_defaults=true

# ask "Question" "default" -> prints the answer, or the default when blank.
ask() {
    local answer=""
    if ! $assume_defaults; then
        read -r -p "$1 " answer
    fi
    echo "${answer:-$2}"
}

# yes_no "Question" "y|n" -> exit status 0 for yes.
yes_no() {
    local hint="[y/N]"
    [ "$2" = "y" ] && hint="[Y/n]"
    case "$(ask "$1 $hint" "$2")" in
        [Yy]*) return 0 ;;
        *) return 1 ;;
    esac
}

fail() {
    echo "Error: $*" >&2
    exit 1
}

# --- Zig -----------------------------------------------------------------------

command -v zig >/dev/null 2>&1 || fail "zig was not found. Install Zig 0.16 or 0.17 from https://ziglang.org/download/ and add it to your PATH."
zig_version="$(zig version)"
case "$zig_version" in
    0.16.* | 0.17.*) echo "Zig $zig_version" ;;
    *) echo "Warning: Zig $zig_version is not tested. DiskMosaic needs Zig 0.16 or 0.17." >&2 ;;
esac

# --- What to build for -------------------------------------------------------------

case "$(uname -s)" in
    Linux*) host=linux ;;
    Darwin*) host=macos ;;
    MINGW* | MSYS* | CYGWIN*) host=windows ;;
    *) host=unknown ;;
esac

target_args=()
target=$host
if [ "$host" = "unknown" ]; then
    echo "This system ($(uname -s)) isn't one DiskMosaic is built for here."
    target=windows
fi
echo
echo "This computer runs: $host"
if [ "$host" = "linux" ] || [ "$host" = "macos" ]; then
    echo "  1) Build for this computer"
    echo "  2) Build for Windows (x86_64), using the raylib copy in vendor/raylib"
    choice="$(ask "Choose 1 or 2 [1]:" 1)"
else
    # On Windows the two are the same; anywhere else only Windows builds.
    choice=1
    [ "$host" = "unknown" ] && choice=2
fi
case "$choice" in
    1) ;;
    2)
        target=windows
        target_args=(-Dtarget=x86_64-windows-gnu)
        ;;
    *) fail "Please choose 1 or 2." ;;
esac

# --- Options -----------------------------------------------------------------------

echo
build_args=()
if yes_no "Release build (fast, no console window on Windows)? No makes a debug build." y; then
    build_args+=(-Doptimize=ReleaseFast)
    build_type=release
else
    build_type=debug
fi

# raylib: Windows has a copy in the repo; Linux and macOS need one.
echo
case "$target" in
    windows) raylib_hint="Leave blank to use the copy in vendor/raylib." ;;
    macos) raylib_hint="Leave blank to use raylib from Homebrew (brew install raylib pkg-config)." ;;
    *) raylib_hint="Leave blank to use a raylib installed on the system (found with pkg-config)." ;;
esac
echo "raylib 5.5: the folder that holds its lib and include folders."
echo "$raylib_hint"
raylib_path="$(ask "raylib folder (optional):" "")"
# Drop quotes around a pasted path, and expand a leading ~.
raylib_path="${raylib_path#[\"\']}"
raylib_path="${raylib_path%[\"\']}"
raylib_path="${raylib_path/#\~/$HOME}"
if [ -n "$raylib_path" ]; then
    [ -d "$raylib_path/lib" ] && [ -d "$raylib_path/include" ] || fail "\"$raylib_path\" doesn't hold lib and include folders."
    build_args+=("-Draylib_path=$raylib_path")
elif [ "$target" = "linux" ] && ! pkg-config --exists raylib 2>/dev/null; then
    echo "Warning: no raylib was found with pkg-config, so the build will likely fail." >&2
    echo "         Download raylib-5.5_linux_amd64.tar.gz from https://github.com/raysan5/raylib/releases/tag/5.5," >&2
    echo "         unpack it, and give its folder above. See GETTING_STARTED.md." >&2
fi

echo
run_tests=false
yes_no "Run the tests before building?" n && run_tests=true

# --- Build ---------------------------------------------------------------------------

echo
if $run_tests; then
    echo "> zig build test ${target_args[*]-} ${build_args[*]-}"
    zig build test ${target_args[@]+"${target_args[@]}"} ${build_args[@]+"${build_args[@]}"} || fail "The tests failed."
    echo "Tests passed."
fi
echo "> zig build ${target_args[*]-} ${build_args[*]-}"
zig build ${target_args[@]+"${target_args[@]}"} ${build_args[@]+"${build_args[@]}"} || fail "The build failed. See the messages above."

exe=zig-out/bin/diskmosaic
[ "$target" = "windows" ] && exe=zig-out/bin/diskmosaic.exe
echo
echo "Built a $build_type version: $exe"

# --- Start it ------------------------------------------------------------------------

# Only an app built for this computer can run here.
if [ "$target" != "$host" ]; then
    echo "Copy it to a $target computer to run it."
    exit 0
fi
$assume_defaults && exit 0
if yes_no "Start DiskMosaic now?" y; then
    # In its own process and session, so closing this terminal leaves the
    # app open. setsid -f (Linux) has started it before returning; where
    # there is no setsid -f (macOS, Git Bash), nohup does the same job.
    if ! setsid -f "$exe" </dev/null >/dev/null 2>&1; then
        nohup "$exe" </dev/null >/dev/null 2>&1 &
        disown
    fi
    echo "DiskMosaic is starting."
fi
