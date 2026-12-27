#!/usr/bin/env sh

# Synopsis:
# Test bin/run-program.sh by running the programs in program-tests with a
# stand-in for the caller on the other end of the two named pipes.

# Output:
# One line per test, and the differences for each test that fails.

# Example:
# ./bin/run-program-tests.sh

exit_code=0

# Runs the program, answers each call with the next argument (or "ok" once
# they run out), and compares the calls, the output and the exit code.
check() {
    name="$1"
    program_dir=$(realpath "program-tests/$2")
    expected_calls=$(printf '%b' "$3")
    expected_output="$4"
    expected_exit_code="$5"
    shift 5
    work_dir=$(mktemp -d)
    mkfifo "${work_dir}/calls" "${work_dir}/replies"
    touch "${work_dir}/received"

    # Both pipes stay open here for the whole run, so that neither side sees
    # an end of file before the program ends.
    exec 3<> "${work_dir}/calls" 4<> "${work_dir}/replies"

    INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
        bin/run-program.sh "${program_dir}" > "${work_dir}/output" 2>&1 &
    pid=$!

    (
        while IFS= read -r line <&3; do
            echo "${line}" >> "${work_dir}/received"
            case "${line}" in @*) continue ;; esac
            printf '%b\n' "${1:-ok}" >&4
            [ $# -gt 0 ] && shift
        done
    ) &
    caller=$!

    wait "${pid}"
    actual_exit_code=$?
    kill "${caller}"
    wait "${caller}" 2> /dev/null
    exec 3<&- 4>&-
    calls=$(cat "${work_dir}/received")
    output=$(cat "${work_dir}/output")

    case "${output}" in
        *"${expected_output}"*) output_matches=true ;;
        *) output_matches=false ;;
    esac

    if [ "${calls}" = "${expected_calls}" ] && [ "${output_matches}" = true ] && [ "${actual_exit_code}" = "${expected_exit_code}" ]; then
        echo "${name}: passed"
    else
        echo "${name}: failed"
        echo "calls: expected '${expected_calls}', got '${calls}'"
        echo "output: expected to find '${expected_output}' in '${output}'"
        echo "exit code: expected ${expected_exit_code}, got ${actual_exit_code}"
        exit_code=1
    fi
}

check "calls carry their lines and replies reach the program" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.structured_errors\nprogram_started\t1\nmove\t3\ncan_move\t4\nturn_left\t5' "finished" 3 \
    'ok' 'ok' 'ok\ttrue' 'ok'

check "a false reply takes the other branch" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.structured_errors\nprogram_started\t1\nmove\t3\ncan_move\t4\nturn_right\t7' "finished" 3 \
    'ok' 'ok' 'ok\tfalse' 'ok'

check "an error reply stops the program with exit code 1" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.structured_errors\nprogram_started\t1\nmove\t3' "" 1 \
    'ok' 'error\tYou walked into a wall'

check "a done reply stops the program with exit code 0" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.structured_errors\nprogram_started\t1\nmove\t3' "" 0 \
    'ok' 'done'

check "a syntax error names its line and runs nothing" syntax-error \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.structured_errors\n@error_raised\tsyntax\t3\tParseError\tMissing closing '"'}'"' in statement block or type definition.\tfile\tmain.ps1\tstart_column\t12\tend_line\t3\tend_column\t13\traw\tmain.ps1:3: Missing closing '"'}'"' in statement block or type definition.' "main.ps1:3" 1

check "an error that nothing catches is sent with its place and its stack" runtime-error \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.structured_errors\nprogram_started\t1\nmove\t5\n@error_raised\truntime\t3\tDivideByZeroException\tAttempted to divide by zero.\tfile\tmain.ps1\tstart_column\t3\tend_line\t3\tend_column\t14\traw\tRuntimeException: main.ps1:3\\nLine |\\n   3 |    $x = $n / 0\\n     |    ~~~~~~~~~~~\\n     | Attempted to divide by zero.\n@error_frame_added\t3\tmain.ps1\tboom\n@error_frame_added\t6\tmain.ps1\t' "Attempted to divide by zero." 1

exit ${exit_code}
