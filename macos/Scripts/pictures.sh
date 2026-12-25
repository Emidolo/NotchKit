#!/bin/bash
# Takes a picture of the school pages with made-up data, for looking at a pull request without a Mac.
# Only for a machine that is thrown away: it writes over NotchKit's saved homework, classes and settings.
set -euo pipefail
[ -n "${CI:-}" ] || { echo "This replaces NotchKit's saved data, so it only runs in CI." >&2; exit 1; }
cd "$(dirname "$0")/.."
out=build/pictures data="$HOME/Library/Application Support/NotchKit" id=dev.emidolo.NotchKit
mkdir -p "$out" "$data" build/vigia/api "$HOME/Documents/NotchKit Notes"

today=$(date +%F) tomorrow=$(date -v+1d +%F) late=$(date -v-2d +%F)
cat > "$data/study.json" <<JSON
{"timer":{"focusMinutes":25,"restMinutes":5,"phase":"focus","status":"ready","end":0,"left":0,"completed":1,"countedTo":0,"focused":3000,"day":"$today"},
 "tasks":[{"id":"6F9619FF-8B86-D011-B42D-00C04FC964F1","title":"Ensayo de historia","due":"$tomorrow","typed":"Ensayo de historia para mañana"},
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964F2","title":"Mate, ejercicios 1 a 20","due":"$late"},
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964F3","title":"Leer el capítulo 4"},
          {"id":"6F9619FF-8B86-D011-B42D-00C04FC964F4","title":"Read chapter 2","done":"$today"}]}
JSON
# The first class starts in eight minutes, so the notch counts down to it.
printf 'domingo a sabado %s-%s Cálculo @ A-204\ndomingo a sabado %s-24:00 Física @ Lab 3\n' "$(date -v+8M +%H:%M)" "$(date -v+30M +%H:%M)" "$(date -v+40M +%H:%M)" > "$data/schedule.txt"
printf -- '- 09:12 Ask about the exam\n- 10:40 Integrales por partes\n' > "$HOME/Documents/NotchKit Notes/$today.md"
echo '{"total":5,"up":3,"down":[{"id":1,"name":"Blog","message":"HTTP 502","since":1700000000000}],"unknown":1}' > build/vigia/api/summary
echo '{"monitors":[{"id":1,"name":"Blog","enabled":true,"status":"down","message":"HTTP 502"},{"id":2,"name":"Shop","enabled":true,"status":"up","message":"200","lastMs":84},{"id":3,"name":"Bot","enabled":true,"status":"up","message":"running"},{"id":4,"name":"Backup","enabled":true,"status":"up","stale":true},{"id":5,"name":"Old site","enabled":false,"status":"pending"}]}' > build/vigia/api/monitors
python3 -m http.server 4880 --bind 127.0.0.1 --directory build/vigia >/dev/null 2>&1 &
trap 'kill %1; pkill -x NotchKit || true' EXIT

picture() { # name, seconds, arguments
    local name=$1 wait=$2; shift 2
    pkill -x NotchKit && sleep 1 || true
    open build/NotchKit.app --args "$@"
    sleep "$wait"
    screencapture -x "$out/$name.png"
    pgrep -x NotchKit >/dev/null || { echo "NotchKit is gone after $name" >&2; ls ~/Library/Logs/DiagnosticReports >&2; exit 1; }
}
picture study 5 --open study
picture notes 4 --open study --study-page notes
picture classes 4 --open study --study-page classes
picture timetable 4 --open study --study-page timetable
picture dictation 4 --open dictation
picture monitor 4 --open monitor
picture all-tools 4 --open all-tools
# A Mac without a camera notch draws the closed one only on the other sides.
defaults write $id notchEdge bottom
printf 'domingo a sabado %s-24:00 Cálculo @ A-204\n' "$(date -v+5M +%H:%M)" > "$data/schedule.txt"
picture notice 2
picture closed 7
defaults delete $id notchEdge
defaults write $id schoolMode -bool true
picture school-home 4 --open
picture school-tools 4 --open all-tools
