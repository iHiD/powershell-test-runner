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
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t3\nmove\t3\n@line_started\t4\ncan_move\t4\n@line_started\t5\nturn_left\t5\n@line_started\t9\n@stdout_written\t9\tfinished\\n\n@line_started\t10' "" 3 \
    'ok' 'ok' 'ok\ttrue' 'ok'

check "a false reply takes the other branch" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t3\nmove\t3\n@line_started\t4\ncan_move\t4\n@line_started\t7\nturn_right\t7\n@line_started\t9\n@stdout_written\t9\tfinished\\n\n@line_started\t10' "" 3 \
    'ok' 'ok' 'ok\tfalse' 'ok'

check "an error reply stops the program with exit code 1" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t3\nmove\t3' "" 1 \
    'ok' 'error\tYou walked into a wall'

check "a done reply stops the program with exit code 0" maze \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t3\nmove\t3' "" 0 \
    'ok' 'done'

check "a syntax error names its line and runs nothing" syntax-error \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@error_raised\tsyntax\t3\tParseError\tMissing closing '"'}'"' in statement block or type definition.\tfile\tmain.ps1\tstart_column\t12\tend_line\t3\tend_column\t13\traw\tmain.ps1:3: Missing closing '"'}'"' in statement block or type definition.' "main.ps1:3" 1

check "each line that runs and each variable it changes are sent" lines \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t12\n@line_started\t3\n@variable_changed\t3\tsteps\t2\n@line_started\t4\n@variable_changed\t4\ttaken\t0\n@line_started\t5\n@variable_changed\t5\ti\t1\n@line_started\t6\nmove\t6\n@line_started\t7\n@variable_changed\t7\ttaken\t1\n@line_started\t5\n@variable_changed\t5\ti\t2\n@line_started\t6\nmove\t6\n@line_started\t7\n@variable_changed\t7\ttaken\t2\n@line_started\t9\n@variable_changed\t12\ttotal\t2\n@line_started\t13\ncan_move\t13\nturn_right\t13\n@line_started\t14\n@line_started\t3\n@variable_changed\t3\tsteps\t1\n@line_started\t4\n@variable_changed\t4\ttaken\t0\n@line_started\t5\n@variable_changed\t5\ti\t1\n@line_started\t6\nmove\t6\n@line_started\t7\n@variable_changed\t7\ttaken\t1\n@line_started\t9\n@variable_changed\t14\ttotal\t3\n@line_started\t15\n@stdout_written\t15\ttotal 3\\n' "" 0 \
    'ok' 'ok' 'ok' 'ok\tfalse' 'ok' 'ok' 'ok'

check "an error that nothing catches is sent with its place and its stack" runtime-error \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t5\nmove\t5\n@line_started\t6\n@line_started\t2\n@variable_changed\t2\tn\t3\n@line_started\t3\n@error_raised\truntime\t3\tDivideByZeroException\tAttempted to divide by zero.\tfile\tmain.ps1\tstart_column\t3\tend_line\t3\tend_column\t14\traw\tRuntimeException: main.ps1:3\\nLine |\\n   3 |    $x = $n / 0\\n     |    ~~~~~~~~~~~\\n     | Attempted to divide by zero.\n@error_frame_added\t3\tmain.ps1\tboom\n@error_frame_added\t6\tmain.ps1\t' "Attempted to divide by zero." 1

check "each print is sent with its line in place of the output" output \
    '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n@line_started\t1\nprogram_started\t1\n@line_started\t5\n@stdout_written\t5\tfirst\\n\n@line_started\t6\n@line_started\t2\n@variable_changed\t2\tword\t'"'hi'"'\n@line_started\t3\n@stdout_written\t3\tsaid hi\\n\n@line_started\t7\n@line_started\t2\n@variable_changed\t2\tword\t'"'nothing'"'\n@line_started\t3\n@variable_changed\t7\tquiet\t'"'said nothing'"'\n@line_started\t8\n@stdout_written\t8\ton\n@line_started\t9\nmove\t9\n@line_started\t10\n@stdout_written\t10\t the screen\\n\n@line_started\t11\n@stdout_written\t11\t1\\n\n@stdout_written\t11\ttab\\there\\n' "" 0

# The trace stops after 10,000 lines, and the program carries on.
name="the lines stop being sent after 10,000"
work_dir=$(mktemp -d)
mkfifo "${work_dir}/calls" "${work_dir}/replies"
exec 3<> "${work_dir}/calls" 4<> "${work_dir}/replies"
INTEROP_CALLS="${work_dir}/calls" INTEROP_REPLIES="${work_dir}/replies" \
    bin/run-program.sh "$(realpath program-tests/line-limit)" > "${work_dir}/output" 2>&1 &
pid=$!
(
    while IFS= read -r line <&3; do
        echo "${line}" >> "${work_dir}/received"
        case "${line}" in @*) continue ;; esac
        printf 'ok\n' >&4
    done
) &
caller=$!
wait "${pid}"
kill "${caller}"
wait "${caller}" 2> /dev/null
exec 3<&- 4>&-
started=$(grep -c '^@line_started' "${work_dir}/received")
ending=$(tail -n 2 "${work_dir}/received" | tr '\t\n' ' |')
if [ "${started}" = 10000 ] && [ "${ending}" = '@lines_stopped 3|move 6|' ]; then
    echo "${name}: passed"
else
    echo "${name}: failed"
    echo "expected 10000 lines, then '@lines_stopped 3|move 6|', got ${started} lines, then '${ending}'"
    exit_code=1
fi

exit ${exit_code}
