#!/usr/bin/env sh

# Synopsis:
# Run a program once.
# The program talks to its caller over the two named pipes in INTEROP_CALLS and INTEROP_REPLIES.

# Arguments:
# $1: path to the folder that holds main.ps1

# Output:
# The program's own output and exit code.

# Example:
# INTEROP_CALLS=path/to/calls INTEROP_REPLIES=path/to/replies ./bin/run-program.sh path/to/program/folder/

if [ -z "$1" ]; then
    echo "usage: ./bin/run-program.sh path/to/program/folder/"
    exit 1
fi

# The program inherits this open end of the calls pipe, so a caller that reads
# the pipe until it closes also reads the program's calls.
if [ -n "${INTEROP_CALLS:-}" ]; then
    exec 9> "${INTEROP_CALLS}"
    printf '@launched\ttests.results_per_test\tprograms.stdout\tprograms.executed_lines\tprograms.structured_errors\tprograms.stdout_per_line\n' >&9
fi

# program/report-errors.ps1 runs main.ps1 and sends its error to the caller as data.
# Here it runs program/stdout-per-line.ps1 in place of main.ps1, which sends each
# print with its line, and that runs program/trace-lines.ps1, which runs main.ps1
# and sends each line of it that runs.
program_dir="$(cd "$(dirname "$0")/../program" && pwd)"

cd "$1" || exit 1

# Keep colour codes out of PowerShell's error messages
export TERM=dumb

exec pwsh -NoLogo -NoProfile -NonInteractive -File "${program_dir}/report-errors.ps1"
