#!/usr/bin/env bash
# Mock tests for check.sh. No network access needed:
# a fake curl (tests/mock-curl.sh) serves canned responses per scenario.
set -u

cd "$(dirname "$0")/.." || exit 1

BIN_DIR=$(mktemp -d)
trap 'rm -rf "$BIN_DIR"' EXIT
cp tests/mock-curl.sh "$BIN_DIR/curl"
chmod +x "$BIN_DIR/curl"

PASS=0; FAIL=0

run_check() { # scenario, extra args...
    local scenario="$1"; shift
    MOCK_SCENARIO="$scenario" UNLOCKCHECK_RETRY_DELAY=0 \
        PATH="$BIN_DIR:$PATH" bash check.sh -4 --lang zh "$@"
}

assert_status() { # scenario service expected-status
    local scenario="$1" service="$2" expected="$3"
    local out
    out=$(run_check "$scenario" --only "$service" --json)
    if printf '%s' "$out" | grep -q "\"service\":\"$service\",\"name\":[^}]*\"status\":\"$expected\""; then
        PASS=$((PASS + 1))
        printf 'ok   %-22s %-8s -> %s\n' "$scenario" "$service" "$expected"
    else
        FAIL=$((FAIL + 1))
        printf 'FAIL %-22s %-8s -> expected %s\n     %s\n' \
            "$scenario" "$service" "$expected" "$out"
    fi
}

assert_contains() { # description, needle, output
    if printf '%s' "$3" | grep -qF "$2"; then
        PASS=$((PASS + 1)); printf 'ok   %s\n' "$1"
    else
        FAIL=$((FAIL + 1)); printf 'FAIL %s (missing: %s)\n     %s\n' "$1" "$2" "$3"
    fi
}

# Everything unlocked
for svc in netflix disney youtube prime chatgpt gemini claude; do
    assert_status all-unlocked "$svc" unlocked
done
assert_status all-unlocked muse reachable

# Netflix branches
assert_status nf-originals netflix limited
assert_status nf-unsupported netflix unsupported
assert_status nf-blocked netflix blocked
assert_status nf-network netflix network_error

# Disney+ branches
assert_status disney-unsupported disney unsupported
assert_status disney-blocked disney blocked
assert_status disney-soon disney limited

# YouTube / Prime branches
assert_status yt-unavailable youtube unsupported
assert_status yt-cn youtube unsupported
assert_status yt-us-default youtube unsupported
assert_status prime-restricted prime unsupported
assert_status prime-blocked prime challenge
assert_status prime-403 prime challenge

# AI branches
assert_status chatgpt-unsupported chatgpt unsupported
assert_status chatgpt-webonly chatgpt limited
assert_status chatgpt-appblocked chatgpt limited
assert_status gemini-unavailable gemini unsupported
assert_status gemini-unknown gemini unknown
assert_status gemini-cn gemini unsupported
assert_status gemini-app-flag gemini unlocked
assert_status gemini-landing gemini unlocked
assert_status gemini-ru gemini unsupported
assert_status claude-unavailable claude unsupported
assert_status claude-challenge claude challenge
assert_status gemini-403 gemini challenge
assert_status muse-challenge muse challenge
assert_status muse-unsupported muse unsupported

# Table output and region display
out=$(run_check all-unlocked)
assert_contains "table shows exit IP" "203.0.113.10" "$out"
assert_contains "table shows unlocked" "已解锁" "$out"
assert_contains "table shows Netflix region" "US" "$out"
assert_contains "table lists all 8 services" "Muse" "$out"

# Verbose evidence is short and carries no URLs
out=$(run_check all-unlocked --verbose)
assert_contains "verbose shows probe evidence" "非自制剧可用" "$out"
if printf '%s' "$out" | grep -q 'http'; then
    FAIL=$((FAIL + 1)); printf 'FAIL verbose output contains a URL\n     %s\n' "$out"
else
    PASS=$((PASS + 1)); printf 'ok   verbose output has no URLs\n'
fi

# JSON is valid JSON
out=$(run_check all-unlocked --json)
if command -v python3 >/dev/null 2>&1; then
    if printf '%s' "$out" | python3 -m json.tool >/dev/null 2>&1; then
        PASS=$((PASS + 1)); printf 'ok   json output parses\n'
    else
        FAIL=$((FAIL + 1)); printf 'FAIL json output does not parse\n     %s\n' "$out"
    fi
fi

# Proxy flag is accepted and shown without credentials
out=$(MOCK_SCENARIO=all-unlocked UNLOCKCHECK_RETRY_DELAY=0 \
    PATH="$BIN_DIR:$PATH" bash check.sh --lang zh --only netflix \
    --proxy 'socks5h://user:secret@127.0.0.1:1080')
assert_contains "proxy run works" "已解锁" "$out"
if printf '%s' "$out" | grep -q 'secret'; then
    FAIL=$((FAIL + 1)); printf 'FAIL proxy credentials leaked into output\n'
else
    PASS=$((PASS + 1)); printf 'ok   proxy credentials not shown\n'
fi

# --only tolerates spaces and case, --lang tolerates region suffixes
out=$(MOCK_SCENARIO=all-unlocked UNLOCKCHECK_RETRY_DELAY=0 \
    PATH="$BIN_DIR:$PATH" bash check.sh -4 --lang zh-CN --only 'Netflix, ChatGPT')
assert_contains "only list with spaces and case" "已解锁" "$out"

# Bad input is rejected
if bash check.sh --only nosuchservice >/dev/null 2>&1; then
    FAIL=$((FAIL + 1)); printf 'FAIL unknown service accepted\n'
else
    PASS=$((PASS + 1)); printf 'ok   unknown service rejected\n'
fi
if bash check.sh --only '' >/dev/null 2>&1; then
    FAIL=$((FAIL + 1)); printf 'FAIL empty --only accepted\n'
else
    PASS=$((PASS + 1)); printf 'ok   empty --only rejected\n'
fi
if bash check.sh --proxy= >/dev/null 2>&1; then
    FAIL=$((FAIL + 1)); printf 'FAIL empty --proxy accepted\n'
else
    PASS=$((PASS + 1)); printf 'ok   empty --proxy rejected\n'
fi
if bash check.sh --timeout 999 >/dev/null 2>&1; then
    FAIL=$((FAIL + 1)); printf 'FAIL bad timeout accepted\n'
else
    PASS=$((PASS + 1)); printf 'ok   bad timeout rejected\n'
fi

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
