#!/bin/bash
# Opens, reads and clicks gas's popup through macOS's accessibility tree.
# usage: gas-ui.sh open-popup | text | wait-text <text> [seconds] | click <button> <text in its row>
set -euo pipefail

ui() {
  osascript -l JavaScript - "$@" <<'JS'
function run(argv) {
  const gas = Application("System Events").processes.byName("AgentUsageApp")
  const read = (get) => { try { const value = get(); return value === null || value === undefined ? "" : String(value) } catch (_) { return "" } }
  const icon = () => { const bars = gas.menuBars(); return bars[bars.length - 1].menuBarItems[0] }
  // The popup hangs under the menu bar item; gas's windows are only its floating panel.
  const popup = () => icon().uiElements().find((element) => read(() => element.role()) === "AXPopover")
  const words = (element) => [read(() => element.name()), read(() => element.value()), read(() => element.description())].filter((text) => text)
  const shown = popup()
  if (argv[0] === "open") {
    // A second click would close it.
    if (!shown) icon().click()
    return shown ? "open" : ""
  }
  const elements = shown ? shown.entireContents() : []
  if (argv[0] === "text") return elements.map((element) => read(() => element.role()) + "\t" + words(element).join(" | ")).join("\n")
  const buttons = elements.filter((element) => read(() => element.role()) === "AXButton")
  let button = buttons.find((element) => words(element).includes(argv[1]))
  if (!button) {
    // Releases up to 1.0.45 give their buttons no name: the wanted one is the last in the row of the text.
    const text = elements.find((element) => words(element).some((word) => word.includes(argv[2])))
    if (!text) return "no text"
    const middle = text.position()[1] + text.size()[1] / 2
    const row = buttons.filter((element) => element.position()[1] <= middle && middle <= element.position()[1] + element.size()[1])
    row.sort((a, b) => a.position()[0] - b.position()[0])
    button = row[row.length - 1]
  }
  if (!button) return "no button"
  button.click()
  return ""
}
JS
}

case "${1:-}" in
  open-popup)
    END=$((SECONDS + 10))
    until [ "$(ui open)" = open ]; do
      [ "$SECONDS" -lt "$END" ] || { echo "gas-ui.sh: the popup did not open in 10 s" >&2; exit 1; }
      sleep 1
    done ;;
  text) ui text ;;
  wait-text)
    END=$((SECONDS + ${3:-10}))
    until [[ "$(ui text)" == *"$2"* ]]; do
      [ "$SECONDS" -lt "$END" ] || { echo "gas-ui.sh: no '$2' in ${3:-10} s" >&2; exit 1; }
      sleep 1
    done ;;
  click)
    ERROR=$(ui click "$2" "$3")
    [ -z "$ERROR" ] || { echo "gas-ui.sh: cannot click '$2': $ERROR" >&2; exit 1; } ;;
  *) echo "usage: gas-ui.sh open-popup | text | wait-text <text> [seconds] | click <button> <text in its row>" >&2; exit 2 ;;
esac
