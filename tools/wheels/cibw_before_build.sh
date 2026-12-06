set -xe
set -o pipefail

PROJECT_DIR="${1:?}"
NUMPY_SRC_DIR="${2:?}"

# iOS and desktop macOS Accelerate builds use the system framework.
build_identifier=${CIBUILDWHEEL_BUILD_IDENTIFIER:-}
if [[ $build_identifier != *-ios_* &&
      ! ( $build_identifier == *-macosx_* && ${INSTALL_OPENBLAS:-true} == false ) ]]; then
    {
        printf '\n----\n\n'
        case "$RUNNER_OS" in
            Linux) cat "$PROJECT_DIR/tools/wheels/LICENSE_linux.txt" ;;
            macOS) cat "$PROJECT_DIR/tools/wheels/LICENSE_osx.txt" ;;
            Windows) cat "$PROJECT_DIR/tools/wheels/LICENSE_win32.txt" ;;
        esac
    } >> "$NUMPY_SRC_DIR/LICENSE.txt"
fi

# use scipy-openblas by default
INSTALL_OPENBLAS=${INSTALL_OPENBLAS:-true}

if [[ $(python -c"import sys; print(sys.maxsize)") < $(python -c"import sys; print(2**33)") ]]; then
    echo "No BLAS used for 32-bit wheels"
    export INSTALL_OPENBLAS=false
fi

# Install OpenBLAS from scipy-openblas32|64
OPENBLAS=""
if [[ "$INSTALL_OPENBLAS" = "true" ]] ; then
    # By default, use scipy-openblas64
    # On 32-bit platforms and on win-arm64, use scipy-openblas32
    OPENBLAS=openblas64
    # Possible values for RUNNER_ARCH in GitHub Actions are: X86, X64, ARM, or ARM64
    if [[ $RUNNER_ARCH == "ARM64" && $RUNNER_OS == "Windows" ]] ; then
        OPENBLAS=openblas32
    fi
fi

# install build dependencies via uv
# log which uv this is: on Linux it comes from the manylinux image, not from setup-uv
uv --version
# the lock file lives in this repo, not in the numpy checkout; the check_lock job in
# wheels.yml verifies it still matches numpy's dependency groups
PYTHON_EXE="$(python -c 'import sys; print(sys.executable)')"

install_groups() {
    uv export --project "$PROJECT_DIR" --no-default-groups --no-emit-project --frozen "$@" | \
        uv pip install --python "$PYTHON_EXE" --no-deps --require-hashes -r -
}

install_mobile_build_tools() (
    local cross_files=("${VIRTUAL_ENV:?cibuildwheel virtual environment is required}"/lib/python*/site-packages/_cross_venv.pth)
    local cross_pth="${cross_files[0]}"
    if [[ ${#cross_files[@]} != 1 || ! -f "$cross_pth" || -e "$cross_pth.disabled" ]]; then
        echo "Expected one active _cross_venv.pth in $VIRTUAL_ENV" >&2
        exit 1
    fi

    # Disable cibuildwheel's target metadata while installing native build tools.
    mv "$cross_pth" "$cross_pth.disabled"
    trap 'mv "$cross_pth.disabled" "$cross_pth"' EXIT
    install_groups --group build
)

case "$build_identifier" in
    *-android_*|*-ios_*)
        # Probe platform metadata afresh for build tools and target OpenBLAS.
        UV_NO_CACHE=true install_mobile_build_tools
        if [[ -n "$OPENBLAS" ]]; then
            UV_NO_CACHE=true install_groups --group "$OPENBLAS"
        fi
        ;;
    *)
        groups=(--group build)
        if [[ -n "$OPENBLAS" ]]; then
            groups+=(--group "$OPENBLAS")
        fi
        install_groups "${groups[@]}"
        ;;
esac

# Configure the pkg-config file for OpenBLAS
if [[ "$INSTALL_OPENBLAS" = "true" ]] ; then
    # The PKG_CONFIG_PATH environment variable will be pointed to this path in
    # cibuildwheel.toml and .github/workflows/wheels.yml. Note that
    # `pkgconf_path` here is only a bash variable local to this file.
    pkgconf_path=$PROJECT_DIR/.openblas
    echo pkgconf_path is $pkgconf_path, OPENBLAS is ${OPENBLAS}
    rm -rf $pkgconf_path
    mkdir -p $pkgconf_path
    python -c "import scipy_${OPENBLAS}; print(scipy_${OPENBLAS}.get_pkg_config())" > $pkgconf_path/scipy-openblas.pc

    # Copy scipy-openblas DLL's to a fixed location so we can point delvewheel
    # at it in `repair_windows.sh` (needed only on Windows because of the lack
    # of RPATH support).
    if [[ $RUNNER_OS == "Windows" ]]; then
        python <<EOF
import os, scipy_${OPENBLAS}, shutil
srcdir = os.path.join(os.path.dirname(scipy_${OPENBLAS}.__file__), "lib")
shutil.copytree(srcdir, os.path.join("$pkgconf_path", "lib"))
EOF
    fi
fi
