#!/bin/bash
# Builds HotPaste.exe (runs on macOS/Linux/Windows with .NET SDK 8) and packs dist/HotPaste-windows.zip.
set -euo pipefail
cd "$(dirname "$0")"
dotnet run --project tests/CoreTests.csproj -nologo
dotnet build HotPaste.csproj -c Release -nologo -v quiet
mkdir -p dist
rm -f dist/HotPaste-windows.zip
cp bin/Release/net48/HotPaste.exe dist/HotPaste.exe
cp README.md dist/
(cd dist && shasum -a 256 HotPaste.exe > SHA256.txt && zip -q -X HotPaste-windows.zip HotPaste.exe README.md SHA256.txt)
cat dist/SHA256.txt
echo "Packed dist/HotPaste-windows.zip"
