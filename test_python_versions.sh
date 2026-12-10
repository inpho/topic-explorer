#!/bin/bash

# Test script to verify README.md instructions work across multiple Python versions
# Uses uv to manage environments and build the Cython extension
# Finishes with a pass/fail matrix, one row per Python version.
#
# Each Python version runs two stages:
#   1. pytest unit suite (uv run pytest)
#   2. integration suite (coverage.sh): live-server URL checks plus the
#      init/prep/train/export/import CLI flows under coverage measurement.
# The integration stage trains k=20/40/60 models repeatedly and is slow —
# expect tens of minutes per Python version. To run only the unit tests, set:
#   SKIP_INTEGRATION=1 ./test_python_versions.sh
# Skipped integrations are reported as SKIPPED in the matrix and do not fail
# the overall result; a FAIL does.

VERSIONS=("3.12" "3.13" "3.14" "3.15")
BASE_DIR="/tmp/vsm_test_$(date +%s)"
SOURCE_DIR="$(pwd)"

echo "Starting Python version testing..."
echo "Source directory: $SOURCE_DIR"
echo "Test directory: $BASE_DIR"
echo ""

# coverage.sh serves its live-server checks on port 8000; a foreign server on
# that port would make every URL check pass against the wrong process. Refuse
# to start rather than report false passes.
if [ "${SKIP_INTEGRATION:-0}" != "1" ] && curl -s -o /dev/null --max-time 2 http://localhost:8000/; then
    echo "FATAL: port 8000 is already in use (coverage.sh needs it)." >&2
    echo "Free the port, or run with SKIP_INTEGRATION=1 for unit tests only." >&2
    exit 1
fi

# Create test directory
mkdir -p "$BASE_DIR"
cp -r "$SOURCE_DIR" "$BASE_DIR/vsm"

cd "$BASE_DIR/vsm"

# Per-version results, appended in VERSIONS order (indexed arrays keep this
# working on bash < 4 as well).
SYNC_RESULTS=()
TEST_RESULTS=()
COV_RESULTS=()
RAN_ON=()
SUMMARIES=()
COV_SUMMARIES=()

# Test each Python version
for VERSION in "${VERSIONS[@]}"; do
    echo "========================================="
    echo "Testing with Python $VERSION"
    echo "========================================="
    
    # Create virtual environment with specific Python version
    echo "Creating virtual environment with Python $VERSION..."

    uv venv --python "$VERSION" --clear
    VENV_RC=$?
    if [ $VENV_RC -ne 0 ]; then
        echo "✗ Could not create a Python $VERSION environment (exit code: $VENV_RC)"
        SYNC_RESULTS+=("venv fail ($VENV_RC)")
        TEST_RESULTS+=("SKIPPED")
        COV_RESULTS+=("SKIPPED")
        RAN_ON+=("")
        SUMMARIES+=("")
        COV_SUMMARIES+=("")
        echo ""
        continue
    fi
    
    # Sync dependencies and build Cython extension
    echo "Syncing dependencies and building Cython extension..."
    uv sync --group dev
    SYNC_RC=$?
    
    # Check if compilation succeeded
    if [ $SYNC_RC -ne 0 ]; then
        echo "✗ Dependencies sync failed (exit code: $SYNC_RC)"
        SYNC_RESULTS+=("fail ($SYNC_RC)")
        TEST_RESULTS+=("SKIPPED")
        COV_RESULTS+=("SKIPPED")
        RAN_ON+=("")
        SUMMARIES+=("")
        COV_SUMMARIES+=("")
        echo ""
        continue
    fi

    echo "✓ Dependencies synced successfully"

    # uv silently substitutes a compatible interpreter when the requested one
    # is incompatible with requires-python; record what actually ran so the
    # matrix cannot report a pass on an interpreter we never tested.
    ACTUAL=$(uv run python -c 'import sys; print("{}.{}".format(*sys.version_info[:2]))')
    if [ "$ACTUAL" != "$VERSION" ]; then
        echo "✗ uv substituted Python $ACTUAL for the requested $VERSION; not running tests"
        SYNC_RESULTS+=("ok")
        TEST_RESULTS+=("MISMATCH")
        COV_RESULTS+=("MISMATCH")
        RAN_ON+=("$ACTUAL")
        SUMMARIES+=("")
        COV_SUMMARIES+=("")
        echo ""
        continue
    fi

    SYNC_RESULTS+=("ok")
    RAN_ON+=("$ACTUAL")
    
    # Run unit tests, keeping a per-version log for the summary matrix
    echo "Running unit tests..."
    uv run pytest 2>&1 | tee "$BASE_DIR/pytest-$VERSION.log"
    TEST_RC=${PIPESTATUS[0]}
    
    if [ $TEST_RC -eq 0 ]; then
        echo "✓ All unit tests passed"
        TEST_RESULTS+=("PASS")
    else
        echo "✗ Some unit tests failed (exit code: $TEST_RC)"
        TEST_RESULTS+=("FAIL")
    fi
    
    # pytest's final summary line, e.g. "92 passed, 13 warnings in 8.30s"
    SUMMARIES+=("$(grep -E '[0-9]+ (passed|failed|errors?)' "$BASE_DIR/pytest-$VERSION.log" \
        | tail -1 | sed 's/^=*//; s/=*$//; s/[[:space:]]*$//' | sed 's/^[[:space:]]*//')")

    # Integration suite (coverage.sh): live-server URL checks plus the
    # init/prep/train/export/import CLI flows. See header for the escape hatch.
    if [ "${SKIP_INTEGRATION:-0}" = "1" ]; then
        echo "Skipping integration suite (SKIP_INTEGRATION=1)"
        COV_RESULTS+=("SKIPPED")
        COV_SUMMARIES+=("")
    else
        echo "Running integration suite (coverage.sh)..."
        uv run bash coverage.sh 2>&1 | tee "$BASE_DIR/coverage-$VERSION.log"
        COV_RC=${PIPESTATUS[0]}

        if [ $COV_RC -eq 0 ]; then
            echo "✓ Integration suite passed"
            COV_RESULTS+=("PASS")
        else
            echo "✗ Integration suite failed (exit code: $COV_RC)"
            COV_RESULTS+=("FAIL ($COV_RC)")
        fi

        # coverage.sh's final line, e.g. "Exiting with code 0"
        COV_SUMMARIES+=("$(grep 'Exiting with code' "$BASE_DIR/coverage-$VERSION.log" \
            | tail -1 | sed 's/^[[:space:]]*//')")
    fi

    echo ""
done

echo "========================================="
echo "Results matrix"
echo "========================================="
printf '%-8s %-12s %-8s %-14s %-16s %-30s %s\n' "Python" "Deps sync" "Tests" "Integration" "Ran on" "Pytest summary" "Coverage exit"
for i in "${!VERSIONS[@]}"; do
    printf '%-8s %-12s %-8s %-14s %-16s %-30s %s\n' \
        "${VERSIONS[$i]}" "${SYNC_RESULTS[$i]}" "${TEST_RESULTS[$i]}" \
        "${COV_RESULTS[$i]}" "${RAN_ON[$i]}" "${SUMMARIES[$i]}" "${COV_SUMMARIES[$i]}"
done

OVERALL=0
for RESULT in "${TEST_RESULTS[@]}"; do
    if [ "$RESULT" != "PASS" ]; then
        OVERALL=1
    fi
done
# Integration only fails the run when it actually ran and failed; an explicit
# SKIP_INTEGRATION skip is neutral. (Rows that never reached integration
# already fail via TEST_RESULTS above.)
for RESULT in "${COV_RESULTS[@]}"; do
    case "$RESULT" in
        FAIL*) OVERALL=1 ;;
    esac
done

echo ""
if [ $OVERALL -eq 0 ]; then
    if [ "${SKIP_INTEGRATION:-0}" = "1" ]; then
        echo "✓ All Python versions passed the unit tests (integration suite skipped)."
    else
        echo "✓ All Python versions passed the unit tests and integration suite."
    fi
else
    echo "✗ Some Python versions did not pass; see the matrix above and the per-version logs in: $BASE_DIR"
fi
echo "Test directory: $BASE_DIR"
echo "You can inspect the results in: $BASE_DIR/vsm"

exit $OVERALL
