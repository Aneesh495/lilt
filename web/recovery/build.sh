#!/bin/sh
set -eu
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
npm run demo -- "$scratch/capture"
rm -rf web/recovery/site
mkdir -p web/recovery/site
cp web/recovery/index.html web/recovery/style.css web/recovery/app.js web/recovery/site/
node web/recovery/capture.cjs "$scratch/capture" web/recovery/site/evidence.json "$GITHUB_SHA"
touch web/recovery/site/.nojekyll
