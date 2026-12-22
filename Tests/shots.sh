set -x
D=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
o=[(k,d) for k,v in json.load(sys.stdin)['devices'].items() if 'iOS-26' in k for d in v]
def pick(n):
    for k,d in reversed(o):
        if n in d['name']: return d['udid']
print(pick('iPhone 16e') or pick('iPhone 17') or pick('iPhone'), pick('iPad Pro 11') or pick('iPad'))")
set -- $D; P=$1; T=$2
xcodebuild -project Tasca.xcodeproj -scheme Tasca -configuration Debug -destination "id=$P" -derivedDataPath /tmp/dd CODE_SIGNING_ALLOWED=NO build > /tmp/sim.log 2>&1 || { grep error: /tmp/sim.log | head; exit 1; }
APP=/tmp/dd/Build/Products/Debug-iphonesimulator/Tasca.app
mkdir -p /tmp/shots
B=app.tasca.documenti
shoot() { # dispositivo nome aspetto
  xcrun simctl terminate $1 $B 2>/dev/null
  xcrun simctl ui $1 appearance $3
  xcrun simctl launch $1 $B -demo -shot $2
  sleep 13
  xcrun simctl io $1 screenshot /tmp/shots/$4-$2-$3.png
}
xcrun simctl boot $P; xcrun simctl bootstatus $P -b; xcrun simctl install $P $APP
xcrun simctl launch $P $B -demo -shot home; sleep 12
for s in home detail code barcode present edit import share empty; do shoot $P $s dark iphone; done
for s in home detail present; do shoot $P $s light iphone; done
xcrun simctl terminate $P $B; xcrun simctl ui $P appearance dark
xcrun simctl io $P recordVideo --codec h264 --force /tmp/shots/tour.mp4 & V=$!
sleep 2; xcrun simctl launch $P $B -demo -shot tour; sleep 9; kill -INT $V; wait $V
# versione vera, senza dati finti: deve aprirsi senza chiudersi
xcrun simctl terminate $P $B
xcrun simctl launch $P $B; sleep 12; xcrun simctl io $P screenshot /tmp/shots/iphone-real-empty.png
xcrun simctl terminate $P $B
xcrun simctl launch $P $B -selftest; sleep 16; xcrun simctl io $P screenshot /tmp/shots/iphone-selftest.png
cp "$(xcrun simctl get_app_container $P $B data)/Documents/selftest.txt" /tmp/shots/
xcrun simctl terminate $P $B
xcrun simctl launch $P $B; sleep 12; xcrun simctl io $P screenshot /tmp/shots/iphone-real-reopen.png
xcrun simctl spawn $P launchctl list | grep -q $B && touch /tmp/shots/real-alive
xcrun simctl shutdown $P
cd /tmp && zip -qr "$GITHUB_WORKSPACE/dist/shots.zip" shots
