#!/usr/bin/env bash
# ==============================================================================
# Pelco-D Controller - Tier 1 Core MC/DC & Branch Coverage Runner (Linux)
#
# Uses Clang source-based code coverage:
#   - Clang 18+: Full MC/DC + Branch + Line coverage (-fcoverage-mcdc)
#   - Clang 13-17: Branch + Region + Line coverage fallback (unless --strict-mcdc)
#
# Usage:
#   ./scripts/ci_mcdc_coverage.sh [options]
#
# Options:
#   --module <Name>      Limit CTest and report to libs/<Name> (e.g. Nmea, Klv)
#   --target <Target>    Build only a specific CMake test target (fast loop)
#   --ctest-regex <Re>   Override CTest -R filter (defaults to --module)
#   --build-dir <Dir>    Build directory (default: <repo>/build_mcdc)
#   --compiler <Bin>     Explicit clang++ binary (default: highest installed)
#   --strict-mcdc        Fail if compiler does not support -fcoverage-mcdc
#   --html               Generate HTML report in <build-dir>/coverage_html
#   --show-uncovered     Print source-level coverage details via llvm-cov show
#   -h, --help           Show this help message
# ==============================================================================

set -euo pipefail

WORKSPACE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${WORKSPACE_DIR}/build_mcdc"
MODULE=""
TARGET=""
CTEST_REGEX=""
CXX_BIN=""
STRICT_MCDC=0
GEN_HTML=0
SHOW_UNCOVERED=0

usage() {
    sed -n '2,21p' "${BASH_SOURCE[0]}"
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --module)
            MODULE="${2:-}"
            shift 2
            ;;
        --target)
            TARGET="${2:-}"
            shift 2
            ;;
        --ctest-regex)
            CTEST_REGEX="${2:-}"
            shift 2
            ;;
        --build-dir)
            BUILD_DIR="${2:-}"
            shift 2
            ;;
        --compiler)
            CXX_BIN="${2:-}"
            shift 2
            ;;
        --strict-mcdc)
            STRICT_MCDC=1
            shift
            ;;
        --html)
            GEN_HTML=1
            shift
            ;;
        --show-uncovered)
            SHOW_UNCOVERED=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "[ERROR] Unknown option: $1" >&2
            usage >&2
            exit 1
            ;;
    esac
done

detect_clang() {
    if [[ -n "${CXX_BIN}" ]]; then
        if ! command -v "${CXX_BIN}" >/dev/null 2>&1; then
            echo "[ERROR] Specified compiler not found: ${CXX_BIN}" >&2
            exit 1
        fi
        return
    fi

    local ver
    for ver in 21 20 19 18 17 16 15 14 13; do
        if command -v "clang++-${ver}" >/dev/null 2>&1; then
            CXX_BIN="clang++-${ver}"
            return
        fi
    done

    if command -v clang++ >/dev/null 2>&1; then
        CXX_BIN="clang++"
        return
    fi

    echo "[ERROR] No clang++ compiler found. Install Clang 18+ for MC/DC coverage." >&2
    exit 1
}

detect_llvm_tool() {
    local base="$1"
    local major="$2"

    if command -v "${base}-${major}" >/dev/null 2>&1; then
        echo "${base}-${major}"
        return
    fi
    if command -v "${base}" >/dev/null 2>&1; then
        echo "${base}"
        return
    fi

    echo "[ERROR] Missing ${base} (tried ${base}-${major} and ${base})." >&2
    exit 1
}

detect_clang
CLANG_MAJOR="$("${CXX_BIN}" -dumpversion | cut -d. -f1)"
C_BIN="${CXX_BIN/clang++/clang}"
if ! command -v "${C_BIN}" >/dev/null 2>&1; then
    C_BIN="clang"
fi

LLVM_PROFDATA="$(detect_llvm_tool llvm-profdata "${CLANG_MAJOR}")"
LLVM_COV="$(detect_llvm_tool llvm-cov "${CLANG_MAJOR}")"

# Probe native MC/DC support (Clang 18+)
HAS_MCDC=0
if printf 'int main(){return 0;}\n' | "${CXX_BIN}" -x c++ -fprofile-instr-generate -fcoverage-mapping -fcoverage-mcdc - -o /dev/null >/dev/null 2>&1; then
    HAS_MCDC=1
fi

COV_FLAGS="-fprofile-instr-generate -fcoverage-mapping"
REPORT_FLAGS=("--show-branch-summary")
SHOW_FLAGS=("--show-branches=count")

if [[ "${HAS_MCDC}" -eq 1 ]]; then
    COV_FLAGS="${COV_FLAGS} -fcoverage-mcdc"
    REPORT_FLAGS+=("--show-mcdc-summary")
    SHOW_FLAGS+=("--show-mcdc")
    echo "[INFO] Compiler: ${CXX_BIN} (Clang ${CLANG_MAJOR}) -> Native MC/DC + Branch coverage enabled."
else
    if [[ "${STRICT_MCDC}" -eq 1 ]]; then
        echo "[ERROR] ${CXX_BIN} (Clang ${CLANG_MAJOR}) does not support -fcoverage-mcdc (requires Clang 18+)." >&2
        exit 1
    fi
    echo "[WARN] Compiler: ${CXX_BIN} (Clang ${CLANG_MAJOR}) lacks -fcoverage-mcdc (requires Clang 18+)."
    echo "[WARN] Falling back to Branch + Region + Line coverage. Pass --strict-mcdc to fail instead."
fi

echo "========================================================================"
echo "Configuring coverage build in: ${BUILD_DIR}"
echo "========================================================================"

cmake -B "${BUILD_DIR}" -S "${WORKSPACE_DIR}" -G Ninja \
    -DCMAKE_CXX_COMPILER="${CXX_BIN}" \
    -DCMAKE_C_COMPILER="${C_BIN}" \
    -DCMAKE_BUILD_TYPE=Debug \
    -DPELCOD_ENABLE_QT=OFF \
    -DPELCOD_BUILD_APPS=OFF \
    -DBUILD_TESTING=ON \
    -DCMAKE_CXX_FLAGS="${COV_FLAGS}" \
    -DCMAKE_EXE_LINKER_FLAGS="${COV_FLAGS}" \
    -DCMAKE_SHARED_LINKER_FLAGS="${COV_FLAGS}"

if [[ -n "${TARGET}" ]]; then
    cmake --build "${BUILD_DIR}" --target "${TARGET}" --parallel "$(nproc)"
else
    cmake --build "${BUILD_DIR}" --parallel "$(nproc)"
fi

PROFRAW_DIR="${BUILD_DIR}/profraw"
PROFDATA_FILE="${BUILD_DIR}/coverage.profdata"
rm -rf "${PROFRAW_DIR}" "${PROFDATA_FILE}"
mkdir -p "${PROFRAW_DIR}"

OBJ_ARGS=()

if [[ -n "${TARGET}" && -z "${CTEST_REGEX}" ]]; then
    TARGET_BIN="$(find "${BUILD_DIR}" -maxdepth 6 -type f -executable -name "${TARGET}" ! -path "*/CMakeFiles/*" | head -n 1)"
    if [[ -z "${TARGET_BIN}" ]]; then
        echo "[ERROR] Built target executable not found: ${TARGET}" >&2
        exit 1
    fi
    echo "========================================================================"
    echo "Running target executable with instrumentation: ${TARGET_BIN}"
    echo "========================================================================"
    LLVM_PROFILE_FILE="${PROFRAW_DIR}/%p-%m.profraw" "${TARGET_BIN}"
    OBJ_ARGS+=("${TARGET_BIN}")
else
    CTEST_ARGS=(--test-dir "${BUILD_DIR}" --output-on-failure -j"$(nproc)")
    if [[ -n "${CTEST_REGEX}" ]]; then
        CTEST_ARGS+=(-R "${CTEST_REGEX}")
    elif [[ -n "${MODULE}" ]]; then
        CTEST_ARGS+=(-R "${MODULE}")
    fi

    echo "========================================================================"
    echo "Running CTest suite with instrumentation"
    echo "========================================================================"
    LLVM_PROFILE_FILE="${PROFRAW_DIR}/%p-%m.profraw" ctest "${CTEST_ARGS[@]}"

    while IFS= read -r -d '' bin; do
        if [[ ${#OBJ_ARGS[@]} -eq 0 ]]; then
            OBJ_ARGS+=("${bin}")
        else
            OBJ_ARGS+=(-object "${bin}")
        fi
    done < <(find "${BUILD_DIR}" -maxdepth 6 -type f -executable \( -name "*Test*" -o -name "*test*" \) ! -path "*/CMakeFiles/*" -print0)
fi

shopt -s nullglob
PROFRAW_FILES=("${PROFRAW_DIR}"/*.profraw)
shopt -u nullglob

if [[ ${#PROFRAW_FILES[@]} -eq 0 ]]; then
    echo "[ERROR] No .profraw files generated in ${PROFRAW_DIR}. Verify tests ran." >&2
    exit 1
fi

"${LLVM_PROFDATA}" merge -sparse "${PROFRAW_FILES[@]}" -o "${PROFDATA_FILE}"

if [[ ${#OBJ_ARGS[@]} -eq 0 ]]; then
    echo "[ERROR] No test executables found under ${BUILD_DIR}." >&2
    exit 1
fi

# Scope strictly to Tier 1 Core sources (exclude tests, Qt adapters, third_party, build dirs)
IGNORE_REGEX="(tests/|third_party/|build[^/]*/|libs/[^/]*Qt/|libs/TestSupport/|/usr/)"
SOURCE_PATHS=()
if [[ -n "${MODULE}" ]]; then
    if [[ ! -d "${WORKSPACE_DIR}/libs/${MODULE}" ]]; then
        echo "[ERROR] Module directory not found: libs/${MODULE}" >&2
        exit 1
    fi
    SOURCE_PATHS+=("${WORKSPACE_DIR}/libs/${MODULE}")
else
    SOURCE_PATHS+=("${WORKSPACE_DIR}/libs")
fi

echo "========================================================================"
echo "Coverage Report (Tier 1 Core: ${MODULE:-all non-Qt libs})"
echo "========================================================================"
"${LLVM_COV}" report \
    "${OBJ_ARGS[@]}" \
    -instr-profile="${PROFDATA_FILE}" \
    -ignore-filename-regex="${IGNORE_REGEX}" \
    "${REPORT_FLAGS[@]}" \
    "${SOURCE_PATHS[@]}"

if [[ "${SHOW_UNCOVERED}" -eq 1 ]]; then
    echo "========================================================================"
    echo "Detailed Source Coverage"
    echo "========================================================================"
    "${LLVM_COV}" show \
        "${OBJ_ARGS[@]}" \
        -instr-profile="${PROFDATA_FILE}" \
        -ignore-filename-regex="${IGNORE_REGEX}" \
        "${SHOW_FLAGS[@]}" \
        "${SOURCE_PATHS[@]}"
fi

if [[ "${GEN_HTML}" -eq 1 ]]; then
    HTML_DIR="${BUILD_DIR}/coverage_html"
    rm -rf "${HTML_DIR}"
    "${LLVM_COV}" show \
        "${OBJ_ARGS[@]}" \
        -instr-profile="${PROFDATA_FILE}" \
        -ignore-filename-regex="${IGNORE_REGEX}" \
        "${SHOW_FLAGS[@]}" \
        -format=html \
        -output-dir="${HTML_DIR}" \
        "${SOURCE_PATHS[@]}"
    echo "[OK] HTML report written to: ${HTML_DIR}/index.html"
fi
