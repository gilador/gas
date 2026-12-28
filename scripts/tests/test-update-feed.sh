#!/bin/bash

E2E="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/e2e"

stop_feed() { [ -z "${FEED_PID:-}" ] || kill "$FEED_PID" 2>/dev/null || true; }

make_files() {
  mkdir -p "$TEST_TMP/files"
  local name
  for name in gas-1.0.46.pkg gas-1.0.46-windows-x64.exe; do
    printf 'bytes of %s' "$name" > "$TEST_TMP/files/$name"
    printf '%s  %s\n' "$(sha256_of "$TEST_TMP/files/$name")" "$name" > "$TEST_TMP/files/$name.sha256"
  done
}

start_feed() {
  make_files
  "$E2E/make-feed-cert.sh" "$TEST_TMP/cert"
  read -r PORT CRL_PORT < <(python3 -c '
import socket
a, b = socket.socket(), socket.socket()
a.bind(("127.0.0.1", 0)); b.bind(("127.0.0.1", 0))
print(a.getsockname()[1], b.getsockname()[1])')
  python3 "$E2E/update-feed.py" --version 1.0.46 --installed 1.0.45 --files "$TEST_TMP/files" --cert "$TEST_TMP/cert" \
    --log "$TEST_TMP/feed.log" --port "$PORT" --crl-port "$CRL_PORT" "$@" >"$TEST_TMP/feed.out" 2>&1 &
  FEED_PID=$!
  trap stop_feed EXIT
  local _
  for _ in $(seq 1 100); do
    grep -q '^READY$' "$TEST_TMP/feed.log" 2>/dev/null && return
    sleep 0.1
  done
  assert_fail "the feed did not start: $(cat "$TEST_TMP/feed.out")"
}

ask() { curl -sS --noproxy '*' --cacert "$TEST_TMP/cert/ca.pem" --connect-to "::127.0.0.1:$PORT" -A gas/1.0.45 "$@"; }

test_latest_names_every_file() {
  start_feed
  local json
  json=$(ask https://api.github.com/repos/gilador/gas/releases/latest)
  assert_eq "$(python3 -c 'import json,sys; r=json.load(sys.stdin); print(r["tag_name"], r["draft"], r["prerelease"], r["html_url"])' <<<"$json")" \
    "v1.0.46 False False https://github.com/gilador/gas/releases/tag/v1.0.46"
  assert_eq "$(python3 -c 'import json,sys; print(" ".join(sorted(a["name"] for a in json.load(sys.stdin)["assets"])))' <<<"$json")" \
    "gas-1.0.46-windows-x64.exe gas-1.0.46-windows-x64.exe.sha256 gas-1.0.46.pkg gas-1.0.46.pkg.sha256"
  assert_contains "$json" "https://github.com/gilador/gas/releases/download/v1.0.46/gas-1.0.46.pkg"
}

test_the_release_page_redirects_to_the_version() {
  start_feed
  assert_eq "$(ask -o /dev/null -w '%{http_code} %{redirect_url}' https://github.com/gilador/gas/releases/latest)" \
    "302 https://github.com/gilador/gas/releases/tag/v1.0.46"
}

test_a_download_goes_through_one_https_redirect() {
  start_feed
  local out
  out=$(ask -L -o "$TEST_TMP/got" -w '%{num_redirects} %{url_effective}' https://github.com/gilador/gas/releases/download/v1.0.46/gas-1.0.46.pkg)
  assert_eq "$out" "1 https://release-assets.githubusercontent.com/gas-1.0.46.pkg"
  cmp "$TEST_TMP/got" "$TEST_TMP/files/gas-1.0.46.pkg"
}

test_corrupt_changes_the_installer_and_not_its_checksum() {
  start_feed --corrupt
  ask -o "$TEST_TMP/got" https://release-assets.githubusercontent.com/gas-1.0.46.pkg
  ask -o "$TEST_TMP/sum" https://release-assets.githubusercontent.com/gas-1.0.46.pkg.sha256
  cmp "$TEST_TMP/sum" "$TEST_TMP/files/gas-1.0.46.pkg.sha256"
  assert_eq "$(wc -c < "$TEST_TMP/got" | tr -d ' ')" "$(wc -c < "$TEST_TMP/files/gas-1.0.46.pkg" | tr -d ' ')"
  assert_fails cmp "$TEST_TMP/got" "$TEST_TMP/files/gas-1.0.46.pkg"
}

test_other_paths_are_not_found() {
  start_feed
  local url
  for url in https://api.github.com/ https://github.com/gilador/gas/releases/download/v1.0.45/gas-1.0.46.pkg \
    https://github.com/repos/gilador/gas/releases/latest https://release-assets.githubusercontent.com/..%2Fcert%2Fserver.key; do
    assert_eq "$(ask -o /dev/null -w '%{http_code}' "$url")" 404
  done
}

test_every_request_is_logged_with_its_host() {
  start_feed
  ask -o /dev/null https://api.github.com/repos/gilador/gas/releases/latest
  ask -o /dev/null -d x=1 https://eu.i.posthog.com/batch/
  assert_eq "$(grep -v '^READY$' "$TEST_TMP/feed.log")" "api.github.com GET /repos/gilador/gas/releases/latest gas/1.0.45
eu.i.posthog.com POST /batch/ gas/1.0.45"
}

test_the_revocation_list_is_served() {
  start_feed
  openssl x509 -in "$TEST_TMP/cert/server.pem" -noout -text | grep -q 'URI:http://127.0.0.1:8080/ca.crl'
  curl -sS --noproxy '*' -o "$TEST_TMP/crl" "http://127.0.0.1:$CRL_PORT/ca.crl"
  cmp "$TEST_TMP/crl" "$TEST_TMP/cert/ca.crl"
  assert_eq "$(curl -s --noproxy '*' -o /dev/null -w '%{http_code}' "http://127.0.0.1:$CRL_PORT/server.key")" 404
}

test_starts_without_a_name_lookup() {
  mkdir "$TEST_TMP/python"
  echo 'import socket, time; socket.getfqdn = lambda name="": time.sleep(60)' > "$TEST_TMP/python/sitecustomize.py"
  export PYTHONPATH="$TEST_TMP/python"
  start_feed
}

test_refuses_a_version_that_is_not_newer() {
  make_files
  local old
  for old in 1.0.46 1.0.100; do
    assert_fails python3 "$E2E/update-feed.py" --version 1.0.46 --installed "$old" --files "$TEST_TMP/files" --cert "$TEST_TMP" --log "$TEST_TMP/feed.log"
    assert_contains "$LAST_ERR" "is not newer than $old"
  done
}

test_refuses_a_folder_without_the_checksum() {
  make_files
  rm "$TEST_TMP/files/gas-1.0.46.pkg.sha256"
  assert_fails python3 "$E2E/update-feed.py" --version 1.0.46 --installed 1.0.45 --files "$TEST_TMP/files" --cert "$TEST_TMP" --log "$TEST_TMP/feed.log"
  assert_contains "$LAST_ERR" "gas-1.0.46.pkg.sha256"
}

test_the_authority_key_is_gone() {
  "$E2E/make-feed-cert.sh" "$TEST_TMP/cert"
  assert_eq "$(ls "$TEST_TMP/cert" | tr '\n' ' ')" "ca.crl ca.pem server.key server.pem "
  openssl verify -CAfile "$TEST_TMP/cert/ca.pem" "$TEST_TMP/cert/server.pem" >/dev/null
}
