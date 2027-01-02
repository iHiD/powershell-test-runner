. $PSScriptRoot/maze.ps1

function walk($steps) {
  $taken = 0
  foreach ($i in 1..$steps) {
    move
    $taken += 1
  }
  $taken
}

$total = walk 2
if (can-move) { move; turn-left } else { turn-right }
$total = $total + (walk 1)
"total $total"
