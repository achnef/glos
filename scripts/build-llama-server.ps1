# Windows: builds llama.cpp's llama-server (static, CPU with AVX2) as the Tauri sidecar.
# Needs Visual Studio Build Tools, CMake and Git. Run once before `npm run tauri dev`.
$ErrorActionPreference = "Stop"
$Tag = if ($env:LLAMA_TAG) { $env:LLAMA_TAG } else { "b12930" }
$Root = Split-Path -Parent $PSScriptRoot
$Triple = ((rustc -vV | Select-String "^host: ").ToString() -replace "host: ", "").Trim()
$OutDir = Join-Path $Root "src-tauri\binaries"
$Out = Join-Path $OutDir "llama-server-$Triple.exe"
if (Test-Path $Out) { Write-Host "llama-server already built: $Out"; exit 0 }
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$Temp = if ($env:RUNNER_TEMP) { $env:RUNNER_TEMP } else { $env:TEMP }
$Work = Join-Path $Temp "glos-llama-$Tag"
if (-not (Test-Path (Join-Path $Work ".git"))) {
  git clone --depth 1 --branch $Tag https://github.com/ggml-org/llama.cpp $Work
}
cmake -S $Work -B "$Work\build" -DBUILD_SHARED_LIBS=OFF -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=OFF -DGGML_NATIVE=OFF -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON
cmake --build "$Work\build" --config Release --target llama-server -j 4
Copy-Item "$Work\build\bin\Release\llama-server.exe" $Out
Write-Host "built $Out"
