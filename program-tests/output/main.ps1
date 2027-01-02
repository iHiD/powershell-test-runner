. $PSScriptRoot/maze.ps1
function say($word) {
  "said $word"
}
"first"
say "hi"
$quiet = say "nothing"
Write-Host "on" -NoNewline
move
Write-Host " the screen"
Write-Output 1, "tab	here"
