#!/usr/bin/env bash
# tour.sh <phone A|B> <app> <run-id>
set -uo pipefail
cd ~/.capy/work/revl59850
# phones.env (not committed) sets, per phone letter: <L>_UDID (CoreDevice id), <L>_HW (hardware UDID), <L>_IP (WDA host)
. ./phones.env
eval "UDID=\${${1}_UDID} HW=\${${1}_HW} IP=\${${1}_IP}"
case $2 in
  kotlinconf) APP=signed/kotlinconf/KotlinConf.app; BID=com.revyl.dogfood.kotlinconf;;
  wikipedia) APP=signed/wikipedia/Wikipedia.app; BID=com.revyl.dogfood.wikipedia;;
  bluewallet) APP=signed/bluewallet/BlueWallet.app; BID=com.revyl.dogfood.bluewallet;;
esac
U=$(grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' cloudflared.log | head -1)
E=$PWD/eval/Examples/SessionReplayPlayer/eval
EVAL_DIR=$E timeout 1200 .venv/bin/python kit/phone_run.py --app $APP --bundle-id $BID --udid $UDID --hw-udid $HW \
  --wda http://$IP:8100 --mjpeg http://$IP:9100 --endpoint $U --run-id $3 --out runs --scenario $E/apps/$2/scenario-$2.json \
  --device-label "iPhone 17 ($1)" --anchors kit/device-anchors.json ${EXTRA:-} > logs/$3.out 2> logs/$3.err
echo "$3 phone=$1 rc=$? $(tail -1 logs/$3.out)"
