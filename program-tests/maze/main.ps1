. $PSScriptRoot/maze.ps1

move
if (can-move) {
    turn-left
} else {
    turn-right
}
"finished"
exit 3
