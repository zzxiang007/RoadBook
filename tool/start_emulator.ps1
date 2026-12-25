if (Get-Process qemu-system-x86_64 -ErrorAction SilentlyContinue) {
  exit 0
}
Start-Process -FilePath 'D:\AndroidSdk\emulator\emulator.exe' -ArgumentList '-avd', 'RoadBook'