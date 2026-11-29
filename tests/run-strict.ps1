# CI: run a script and fail on script bugs (an unknown command such as a stray `else`, a missing
# method or property), which `pwsh -File` otherwise reports in red and still exits 0 for. Errors
# the script expects and silences (-ErrorAction SilentlyContinue on a missing path) do not count.
param([Parameter(Mandatory)][string]$Script)
$Error.Clear()
& (Resolve-Path -LiteralPath $Script)
$bugs = @($Error | Where-Object {
        $_.FullyQualifiedErrorId -match 'CommandNotFoundException|MethodNotFound|PropertyNotFound|ParameterBindingException|RuntimeException|InvalidOperation'
    })
if ($bugs.Count) {
    $bugs | ForEach-Object { Write-Host "SCRIPT ERROR: $($_.FullyQualifiedErrorId): $_" -ForegroundColor Red }
    exit 1
}
