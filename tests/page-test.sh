#!/bin/bash
# tests/page-test.sh - the scripts of the Commands and Editor pages and js/nut-dw.js, run in a DOM without a browser.
# Needs node with the modules jsdom and jquery (NODE_PATH); run it in a container with the source at /src:
#   docker run --rm --network none -v "$PWD:/src:ro" -e NODE_PATH=<modules> <node image> bash /src/tests/page-test.sh
# The page's own script block is taken from the .page file (PHP tags removed), the requests it makes are held back
# by the test and answered in a chosen order. Checks: an answer that arrives late does not replace or mix into the
# newer one, buttons act on the UPS or file whose data is shown, Save is off while there is nothing loaded to save,
# and a poll that resumes in a visible tab runs once.
SRC=${SRC:-/src}
command -v node >/dev/null || { echo "FAIL node is needed for this test"; exit 2; }
node -e 'require("jsdom"); require("jquery")' || { echo "FAIL the node modules jsdom and jquery are needed (NODE_PATH=$NODE_PATH)"; exit 2; }
exec node "$SRC/tests/page-test.js" "$SRC/source/nut-dw/usr/local/emhttp/plugins/nut-dw"
