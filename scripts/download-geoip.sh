#!/bin/sh
set -e

# Download GeoLite2 database from an external URL before starting the app.
#
# Supports two modes:
#
#   1. Public URL (no auth):
#      GEOIP_DOWNLOAD_URL=https://pub-xxx.r2.dev/GeoLite2-City.mmdb
#
#   2. Private R2 bucket (recommended):
#      GEOIP_DOWNLOAD_URL=https://<account-id>.r2.cloudflarestorage.com/<bucket>/GeoLite2-City.mmdb
#      R2_ACCESS_KEY_ID=<your-access-key>
#      R2_SECRET_ACCESS_KEY=<your-secret-key>
#
# Sets GEOIP_DATABASE_PATH automatically if the download succeeds.

MMDB_PATH="/tmp/GeoLite2-City.mmdb"

if [ -z "$GEOIP_DOWNLOAD_URL" ]; then
  echo "[geoip] GEOIP_DOWNLOAD_URL not set; starting without GeoIP."
  exec node src/server.js
fi

echo "[geoip] Downloading GeoLite2-City database..."

download_success=false

if [ -n "$R2_ACCESS_KEY_ID" ] && [ -n "$R2_SECRET_ACCESS_KEY" ]; then
  # Private R2 bucket – use S3-compatible AWS Signature V4 via curl
  # We use a small node script because shell-only SigV4 is fragile.
  node -e "
    const https = require('node:https');
    const http = require('node:http');
    const crypto = require('node:crypto');
    const fs = require('node:fs');
    const url = new URL(process.env.GEOIP_DOWNLOAD_URL);

    const accessKey = process.env.R2_ACCESS_KEY_ID;
    const secretKey = process.env.R2_SECRET_ACCESS_KEY;
    const region = 'auto';
    const service = 's3';
    const now = new Date();
    const dateStamp = now.toISOString().replace(/[-:T]/g,'').slice(0,8);
    const amzDate = dateStamp + 'T' + now.toISOString().replace(/[-:T]/g,'').slice(8,14) + 'Z';

    function hmac(key, data) { return crypto.createHmac('sha256', key).update(data).digest(); }
    function hexhash(data) { return crypto.createHash('sha256').update(data).digest('hex'); }

    const host = url.hostname;
    const path = url.pathname;
    const headers = { host, 'x-amz-date': amzDate, 'x-amz-content-sha256': 'UNSIGNED-PAYLOAD' };
    const signedHeaderKeys = Object.keys(headers).sort().join(';');
    const canonicalHeaders = Object.keys(headers).sort().map(k => k + ':' + headers[k]).join('\n') + '\n';
    const canonicalRequest = ['GET', path, '', canonicalHeaders, signedHeaderKeys, 'UNSIGNED-PAYLOAD'].join('\n');
    const scope = [dateStamp, region, service, 'aws4_request'].join('/');
    const stringToSign = ['AWS4-HMAC-SHA256', amzDate, scope, hexhash(canonicalRequest)].join('\n');

    let sigKey = hmac('AWS4' + secretKey, dateStamp);
    sigKey = hmac(sigKey, region);
    sigKey = hmac(sigKey, service);
    sigKey = hmac(sigKey, 'aws4_request');
    const signature = hmac(sigKey, stringToSign).toString('hex');

    const auth = 'AWS4-HMAC-SHA256 Credential=' + accessKey + '/' + scope +
      ', SignedHeaders=' + signedHeaderKeys + ', Signature=' + signature;

    const opts = {
      hostname: host, path, method: 'GET',
      headers: { ...headers, Authorization: auth }
    };

    const proto = url.protocol === 'https:' ? https : http;
    proto.get(opts, (res) => {
      if (res.statusCode !== 200) {
        console.error('[geoip] R2 returned HTTP ' + res.statusCode);
        process.exit(1);
      }
      const out = fs.createWriteStream('$MMDB_PATH');
      res.pipe(out);
      out.on('finish', () => { out.close(); process.exit(0); });
    }).on('error', (e) => { console.error('[geoip] ' + e.message); process.exit(1); });
  " && download_success=true
else
  # Public URL – simple curl
  curl -sSfL -o "$MMDB_PATH" "$GEOIP_DOWNLOAD_URL" && download_success=true
fi

if [ "$download_success" = true ] && [ -s "$MMDB_PATH" ]; then
  echo "[geoip] Download complete ($(wc -c < "$MMDB_PATH" | tr -d ' ') bytes) → $MMDB_PATH"
  export GEOIP_DATABASE_PATH="$MMDB_PATH"
elif [ -f "$MMDB_PATH" ]; then
  echo "[geoip] Downloaded file is empty or download failed; starting without GeoIP."
  rm -f "$MMDB_PATH"
else
  echo "[geoip] Download failed; starting without GeoIP."
fi

exec node src/server.js
