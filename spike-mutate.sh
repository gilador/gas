set -euo pipefail
J=Windows/Gas.InstallTests
case "$1" in
  I01-old-build) for f in new/*.exe; do cp old/*.exe "$f"; printf '%s  %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "$(basename "$f")" > "$f.sha256"; done ;;
  I02-settings) sed -i 's/JsonNode.Parse(Settings)!/JsonNode.Parse(Settings.Replace("120", "121"))!/' $J/InstalledGas.cs ;;
  I03-no-feed) sed -i 's/^    \[System.IO.File\]::WriteAllText($hostsFile, $hostsBefore + .*/    # off/' scripts/windows/install-tests.ps1 ;;
  I04-good-download) sed -i 's/if (corrupt) start/if (false) start/' $J/Feed.cs ;;
  I05-no-uninstall) sed -i 's/public static void Uninstall()$/public static void Uninstall() { }\n    public static void Real()/' $J/InstalledGas.cs ;;
  I02-started-by-setup) sed -i 's/^Filename: "{win}\\explorer.exe"; Parameters: """{app}\\Gas.exe"""; Flags: nowait; Check: StartSilently/Filename: "{app}\\Gas.exe"; Flags: nowait; Check: StartSilently/' Windows/Installer/gas.iss ;;
  *) exit 0 ;;
esac
git diff --stat
[ "$1" = I01-old-build ] || ! git diff --quiet
