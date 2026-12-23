#!/usr/bin/env bash
# UnlockCheck - check whether an exit IP can use Netflix, Disney+, YouTube
# Premium, Prime Video, ChatGPT, Gemini, Claude and Muse.
#
# Every service is probed more than once and the probes have to agree before
# anything is reported as unlocked. When they disagree, or a page changes
# shape, the result is "unknown" instead of a guess.
#
# No telemetry, no result upload, no package installation, no remote data
# files. The only dependency is curl.

set -u

VERSION="1.0.6"
UA="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

# Disney+ web client credential. It ships in Disney's own web app and is the
# same for every visitor; it is not a user account credential.
DISNEY_CLIENT_AUTH="ZGlzbmV5JmJyb3dzZXImMS4wLjA.Cu56AgSfBTDag5NiRA81oLHkDZfu5L3CKadnefEAY84"

# Muse launch regions, checked 2026-12-22. EU member states are listed
# individually. Muse also checks the account region at sign-in, so this list
# only tells whether the exit region has launched.
MUSE_REGIONS="US CA MX BR GB AT BE BG HR CY CZ DK EE FI FR DE GR HU IE IT LV LT LU MT NL PL PT RO SK SI ES SE CH NO IS LI JP KR TW HK SG AU NZ AE SA QA KW OM BH IL IN"

TIMEOUT=10
PROXY=""
FAMILY=""          # "", "4", "6"
ONLY=""
JSON=0
VERBOSE=0
USE_COLOR=1
LANG_OPT=""
RETRY_DELAY="${UNLOCKCHECK_RETRY_DELAY:-1}"

ALL_SERVICES="netflix disney youtube prime chatgpt gemini claude muse"

usage() {
    cat <<'EOF'
UnlockCheck - streaming and AI unlock checker

Usage:
  bash check.sh [options]

Options:
  -4                 Check IPv4 only
  -6                 Check IPv6 only
                     (default: check every family that has connectivity)
  --proxy <url>      Check through a proxy, e.g. socks5h://127.0.0.1:1080
                     or http://127.0.0.1:8080
  --only <list>      Comma separated services:
                     netflix,disney,youtube,prime,chatgpt,gemini,claude,muse
  --json             Print JSON instead of a table
  --verbose, -v      Show the probe evidence behind every result
  --timeout <sec>    Per-request timeout, 3-60 (default 10)
  --lang <zh|en>     Output language (default: from $LANG)
  --no-color         Disable colors
  -h, --help         Show this help
  --version          Show version

Examples:
  bash <(curl -fsSL https://raw.githubusercontent.com/LoYuen/UnlockCheck/main/check.sh)
  bash check.sh -4 --only netflix,chatgpt --verbose
  bash check.sh --proxy socks5h://127.0.0.1:1080 --json
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        -4) FAMILY="4"; shift ;;
        -6) FAMILY="6"; shift ;;
        --proxy)
            [ $# -ge 2 ] || { echo "--proxy needs a value" >&2; exit 2; }
            PROXY="$2"; PROXY_SET=1; shift 2 ;;
        --proxy=*) PROXY="${1#--proxy=}"; PROXY_SET=1; shift ;;
        --only)
            [ $# -ge 2 ] || { echo "--only needs a value" >&2; exit 2; }
            ONLY="$2"; ONLY_SET=1; shift 2 ;;
        --only=*) ONLY="${1#--only=}"; ONLY_SET=1; shift ;;
        --json) JSON=1; shift ;;
        --verbose|-v) VERBOSE=1; shift ;;
        --timeout)
            [ $# -ge 2 ] || { echo "--timeout needs a value" >&2; exit 2; }
            TIMEOUT="$2"; shift 2 ;;
        --timeout=*) TIMEOUT="${1#--timeout=}"; shift ;;
        --lang)
            [ $# -ge 2 ] || { echo "--lang needs a value" >&2; exit 2; }
            LANG_OPT="$2"; LANG_SET=1; shift 2 ;;
        --lang=*) LANG_OPT="${1#--lang=}"; LANG_SET=1; shift ;;
        --no-color) USE_COLOR=0; shift ;;
        -h|--help) usage; exit 0 ;;
        --version) echo "UnlockCheck $VERSION"; exit 0 ;;
        *) echo "unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

case "$TIMEOUT" in
    ''|*[!0-9]*) echo "--timeout must be a number" >&2; exit 2 ;;
esac
if [ "$TIMEOUT" -lt 3 ] || [ "$TIMEOUT" -gt 60 ]; then
    echo "--timeout must be between 3 and 60" >&2; exit 2
fi
case "$RETRY_DELAY" in
    ''|*[!0-9]*) RETRY_DELAY=1 ;;
esac

if ! command -v curl >/dev/null 2>&1; then
    echo "curl is required but not found" >&2; exit 1
fi

# Language
if [ -n "${LANG_SET:-}" ]; then
    case "$LANG_OPT" in
        zh*) OUT_LANG="zh" ;;
        en*) OUT_LANG="en" ;;
        *) echo "--lang must be zh or en" >&2; exit 2 ;;
    esac
else
    case "${LANG:-}" in
        zh*) OUT_LANG="zh" ;;
        *) OUT_LANG="en" ;;
    esac
fi

# Selected services, normalized and validated
SERVICES=""
if [ -z "${ONLY_SET:-}" ]; then
    SERVICES="$ALL_SERVICES"
else
    old_ifs="$IFS"; IFS=','
    for item in $ONLY; do
        IFS="$old_ifs"
        item=$(printf '%s' "$item" | tr -d ' \t' | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')
        if [ -z "$item" ]; then IFS=','; continue; fi
        case "$item" in
            netflix) svc="netflix" ;;
            disney|disneyplus|disney+) svc="disney" ;;
            youtube|yt) svc="youtube" ;;
            prime|primevideo|amazon) svc="prime" ;;
            chatgpt|openai) svc="chatgpt" ;;
            gemini) svc="gemini" ;;
            claude) svc="claude" ;;
            muse) svc="muse" ;;
            *) echo "unknown service: $item" >&2; exit 2 ;;
        esac
        case " $SERVICES " in
            *" $svc "*) ;;
            *) SERVICES="${SERVICES:+$SERVICES }$svc" ;;
        esac
        IFS=','
    done
    IFS="$old_ifs"
    if [ -z "$SERVICES" ]; then
        echo "--only needs at least one service" >&2; exit 2
    fi
fi
if [ -n "${PROXY_SET:-}" ] && [ -z "$PROXY" ]; then
    echo "--proxy needs a value" >&2; exit 2
fi

# Colors
if [ "$JSON" -eq 1 ] || [ "$USE_COLOR" -eq 0 ] || [ ! -t 1 ] || [ -n "${NO_COLOR:-}" ]; then
    C_GREEN=""; C_YELLOW=""; C_RED=""; C_GREY=""; C_BOLD=""; C_OFF=""
else
    C_GREEN=$(printf '\033[32m'); C_YELLOW=$(printf '\033[33m')
    C_RED=$(printf '\033[31m'); C_GREY=$(printf '\033[90m')
    C_BOLD=$(printf '\033[1m'); C_OFF=$(printf '\033[0m')
fi

TMPDIR_WORK=$(mktemp -d "${TMPDIR:-/tmp}/unlockcheck.XXXXXX") || exit 1
trap 'rm -rf "$TMPDIR_WORK"' EXIT INT TERM

# ---------------------------------------------------------------------------
# Small helpers
# ---------------------------------------------------------------------------

# t <zh> <en>
t() {
    if [ "$OUT_LANG" = "zh" ]; then printf '%s' "$1"; else printf '%s' "$2"; fi
}

contains() { # file, extended-regex (case-insensitive)
    grep -qiE "$2" "$1" 2>/dev/null
}

contains_fixed() { # file, fixed string (case-insensitive)
    grep -qiF "$2" "$1" 2>/dev/null
}

# extract_first <file> <extended-regex with one capture group>
# grep -o finds the first match; a plain sed substitution on a one-line
# page would greedily skip to the last one.
extract_first() {
    grep -oE "$2" "$1" 2>/dev/null | head -n 1 | sed -E "s/.*$2.*/\\1/"
}

# extract_bool <file> <json-key> -> true / false / ""
# (sed alternation is not portable to macOS, so this goes through grep -E)
extract_bool() {
    grep -oE "\"$2\":[[:space:]]*(true|false)" "$1" 2>/dev/null \
        | head -n 1 | sed 's/.*://; s/[[:space:]]//g'
}

json_escape() {
    printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' \
        -e 's/	/\\t/g' | tr -d '\000-\010\013\014\016-\037'
}

# Strip credentials and query strings from a URL before showing it.
safe_url() {
    printf '%s' "$1" | sed -e 's#://[^/@]*@#://#' -e 's/[?#].*$//'
}

status_label() {
    case "$1" in
        unlocked)      t "已解锁" "Unlocked" ;;
        limited)       t "受限" "Limited" ;;
        unsupported)   t "地区不支持" "Unsupported region" ;;
        blocked)       t "IP 被封" "IP blocked" ;;
        challenge)     t "需过验证" "Verification needed" ;;
        network_error) t "网络失败" "Network error" ;;
        reachable)     t "网页可达" "Reachable" ;;
        *)             t "无法判定" "Unknown" ;;
    esac
}

status_color() {
    case "$1" in
        unlocked) printf '%s' "$C_GREEN" ;;
        limited|reachable|challenge) printf '%s' "$C_YELLOW" ;;
        unsupported|blocked) printf '%s' "$C_RED" ;;
        *) printf '%s' "$C_GREY" ;;
    esac
}

service_name() {
    case "$1" in
        netflix) printf 'Netflix' ;;
        disney)  printf 'Disney+' ;;
        youtube) printf 'YouTube Premium' ;;
        prime)   printf 'Prime Video' ;;
        chatgpt) printf 'ChatGPT' ;;
        gemini)  printf 'Gemini' ;;
        claude)  printf 'Claude' ;;
        muse)    printf 'Muse' ;;
    esac
}

# ---------------------------------------------------------------------------
# HTTP layer
#
# fetch <probe-name> <GET|POST> <url> [data] [content-type] [auth-header]
# Sets FETCH_CODE, FETCH_URL, FETCH_EXIT, FETCH_BODY, FETCH_ERR.
# Transport failures and 429/5xx are retried once.
# ---------------------------------------------------------------------------

FETCH_CODE="000"; FETCH_URL=""; FETCH_EXIT=0; FETCH_BODY=""; FETCH_ERR=""

fetch_once() {
    local name="$1" method="$2" url="$3" data="${4:-}" ctype="${5:-}" auth="${6:-}"
    FETCH_BODY="$TMPDIR_WORK/$name.body"
    local err_file="$TMPDIR_WORK/$name.err"
    local out
    # Build the argument list in a positional-parameter-safe way.
    set -- -sS -L --compressed \
        --max-time "$TIMEOUT" --connect-timeout 5 \
        -A "$UA" \
        -H "Accept-Language: en-US,en;q=0.9" \
        -o "$FETCH_BODY" \
        -w '%{http_code}	%{url_effective}'
    if [ -n "$CURRENT_FAMILY" ]; then
        set -- "$@" "-$CURRENT_FAMILY"
    fi
    if [ -n "$PROXY" ]; then
        set -- "$@" --proxy "$PROXY"
    else
        # Ignore http_proxy/https_proxy from the environment: the point is
        # to measure this exit, and --proxy exists for the explicit case.
        set -- "$@" --noproxy '*'
    fi
    if [ "$method" = "POST" ]; then
        set -- "$@" -X POST --data-raw "$data"
        if [ -n "$ctype" ]; then set -- "$@" -H "Content-Type: $ctype"; fi
    fi
    if [ -n "$auth" ]; then
        set -- "$@" -H "Authorization: $auth"
    fi
    out=$(curl "$@" "$url" 2>"$err_file")
    FETCH_EXIT=$?
    FETCH_CODE=$(printf '%s' "$out" | cut -f1)
    FETCH_URL=$(printf '%s' "$out" | cut -f2-)
    [ -n "$FETCH_CODE" ] || FETCH_CODE="000"
    [ -f "$FETCH_BODY" ] || : > "$FETCH_BODY"
    FETCH_ERR=$(head -n 1 "$err_file" 2>/dev/null | sed -e 's#://[^/@ ]*@#://#g')
}

fetch() {
    fetch_once "$@"
    case "$FETCH_CODE" in
        000|429|502|503|504)
            if [ "$RETRY_DELAY" != "0" ]; then sleep "$RETRY_DELAY"; fi
            fetch_once "$@"
            ;;
    esac
}

# evidence fragment for the last fetch
ev() { # probe label, marker description
    printf '%s HTTP %s %s' "$1" "$FETCH_CODE" "$2"
}

# Gemini reports ISO alpha-3 codes; normalize the common ones to alpha-2 so
# every row uses the same format. Unknown codes pass through unchanged.
alpha3_to_alpha2() {
    case "$1" in
        USA) echo US ;; GBR) echo GB ;; CAN) echo CA ;; AUS) echo AU ;;
        NZL) echo NZ ;; JPN) echo JP ;; KOR) echo KR ;; TWN) echo TW ;;
        HKG) echo HK ;; SGP) echo SG ;; CHN) echo CN ;; IND) echo IN ;;
        DEU) echo DE ;; FRA) echo FR ;; ESP) echo ES ;; ITA) echo IT ;;
        NLD) echo NL ;; CHE) echo CH ;; AUT) echo AT ;; BEL) echo BE ;;
        SWE) echo SE ;; NOR) echo NO ;; DNK) echo DK ;; FIN) echo FI ;;
        IRL) echo IE ;; POL) echo PL ;; PRT) echo PT ;; GRC) echo GR ;;
        CZE) echo CZ ;; BRA) echo BR ;; MEX) echo MX ;; ARG) echo AR ;;
        CHL) echo CL ;; COL) echo CO ;; ZAF) echo ZA ;; TUR) echo TR ;;
        ISR) echo IL ;; ARE) echo AE ;; SAU) echo SA ;; QAT) echo QA ;;
        KWT) echo KW ;; IDN) echo ID ;; MYS) echo MY ;; THA) echo TH ;;
        VNM) echo VN ;; PHL) echo PH ;; RUS) echo RU ;; UKR) echo UA ;;
        AFG) echo AF ;; BLR) echo BY ;; CUB) echo CU ;; IRN) echo IR ;;
        PRK) echo KP ;; SYR) echo SY ;;
        *) echo "$1" ;;
    esac
}

# ---------------------------------------------------------------------------
# Service checkers. Each sets RES_STATUS, RES_REGION, RES_DETAIL, RES_EVIDENCE.
# ---------------------------------------------------------------------------

RES_STATUS="unknown"; RES_REGION=""; RES_DETAIL=""; RES_EVIDENCE=""

set_result() { # status region detail evidence
    RES_STATUS="$1"; RES_REGION="$2"; RES_DETAIL="$3"; RES_EVIDENCE="$4"
}

# --- Netflix ---------------------------------------------------------------
# Two licensed (non-original) titles plus one Netflix original. A title page
# is available when it carries og:video or "isAvailable":true (the original
# probe title has no og:video even when it plays, so isAvailable matters).
# Both licensed titles missing while the original opens means originals only.
netflix_title() { # id -> sets NT_STATE NT_REGION NT_EV
    fetch "nf-$1" GET "https://www.netflix.com/title/$1"
    NT_REGION=$(extract_first "$FETCH_BODY" '"requestCountry":\{[^}]*"id":"([A-Z][A-Z])"')
    if [ -z "$NT_REGION" ]; then
        NT_REGION=$(extract_first "$FETCH_BODY" '"id":"([A-Z][A-Z])","countryName"')
    fi
    local avail
    avail=$(grep -oE '"isAvailable":(true|false)' "$FETCH_BODY" 2>/dev/null | head -n 1)
    if [ "$FETCH_EXIT" -ne 0 ] || [ "$FETCH_CODE" = "000" ]; then
        NT_STATE="network"; NT_EV=$(ev "title/$1" "network-error")
    elif [ "$FETCH_CODE" = "403" ] || contains "$FETCH_BODY" 'pardon the interruption|access denied'; then
        NT_STATE="blocked"; NT_EV=$(ev "title/$1" "blocked-page")
    elif contains_fixed "$FETCH_BODY" 'Oh no!' || [ "$avail" = '"isAvailable":false' ] || [ "$FETCH_CODE" = "404" ]; then
        NT_STATE="unavailable"; NT_EV=$(ev "title/$1" "title-unavailable")
    elif contains_fixed "$FETCH_BODY" 'og:video' || [ "$avail" = '"isAvailable":true' ]; then
        NT_STATE="available"; NT_EV=$(ev "title/$1" "title-available")
    else
        NT_STATE="unknown"; NT_EV=$(ev "title/$1" "no-marker")
    fi
}

check_netflix() {
    netflix_title 81280792; local s1="$NT_STATE" r1="$NT_REGION" e1="$NT_EV"
    netflix_title 70143836; local s2="$NT_STATE" r2="$NT_REGION" e2="$NT_EV"
    local region="${r1:-$r2}"
    local evidence="$e1; $e2"

    if [ "$s1" = "available" ] || [ "$s2" = "available" ]; then
        set_result unlocked "$region" \
            "$(t "非自制剧片库可访问" "Licensed catalog accessible")" "$evidence"
        return
    fi
    if [ "$s1" = "blocked" ] && [ "$s2" = "blocked" ]; then
        set_result blocked "$region" \
            "$(t "Netflix 返回封锁页" "Netflix returned a block page")" "$evidence"
        return
    fi
    if [ "$s1" = "network" ] && [ "$s2" = "network" ]; then
        set_result network_error "" \
            "$(t "连不上 Netflix" "Could not reach Netflix")" "$evidence"
        return
    fi
    if { [ "$s1" = "unavailable" ] || [ "$s1" = "blocked" ]; } \
        && { [ "$s2" = "unavailable" ] || [ "$s2" = "blocked" ]; }; then
        # Both licensed titles are missing. The original decides between
        # "originals only" and "Netflix not available here at all".
        netflix_title 80018499
        evidence="$evidence; $NT_EV"
        region="${region:-$NT_REGION}"
        if [ "$NT_STATE" = "available" ]; then
            set_result limited "$region" \
                "$(t "仅自制剧" "Originals only")" "$evidence"
        elif [ "$NT_STATE" = "unavailable" ]; then
            set_result unsupported "$region" \
                "$(t "自制剧也不可用" "Even originals are unavailable")" "$evidence"
        elif [ "$NT_STATE" = "blocked" ]; then
            set_result blocked "$region" \
                "$(t "Netflix 返回封锁页" "Netflix returned a block page")" "$evidence"
        else
            set_result unknown "$region" \
                "$(t "探针结果不一致" "Probes disagree")" "$evidence"
        fi
        return
    fi
    set_result unknown "$region" \
        "$(t "探针结果不一致" "Probes disagree")" "$evidence"
}

# --- Disney+ ---------------------------------------------------------------
# Device assertion -> token exchange -> session region, cross-checked with
# the public homepage redirect. forbidden-location from the token endpoint
# is Disney's own verdict on this IP.
check_disney() {
    fetch disney-home GET "https://www.disneyplus.com/"
    local home_code="$FETCH_CODE" home_url="$FETCH_URL" home_exit="$FETCH_EXIT"
    local home_preview=0
    case "$home_url" in
        *preview*|*unavailable*) home_preview=1 ;;
    esac
    if contains "$FETCH_BODY" 'not available in your (country|region)|service is not available'; then
        home_preview=1
    fi
    local locale_region
    locale_region=$(printf '%s' "$home_url" \
        | sed -n 's#.*/[a-z][a-z]-\([a-z][a-z]\)/.*#\1#p' \
        | tr 'abcdefghijklmnopqrstuvwxyz' 'ABCDEFGHIJKLMNOPQRSTUVWXYZ')
    local evidence="home HTTP $home_code $(safe_url "$home_url")"

    fetch disney-devices POST "https://disney.api.edge.bamgrid.com/devices" \
        '{"deviceFamily":"browser","applicationRuntime":"chrome","deviceProfile":"windows","attributes":{}}' \
        "application/json; charset=UTF-8" "Bearer $DISNEY_CLIENT_AUTH"
    evidence="$evidence; devices HTTP $FETCH_CODE"
    if [ "$FETCH_EXIT" -ne 0 ] || [ "$FETCH_CODE" = "000" ]; then
        if [ "$home_exit" -ne 0 ]; then
            set_result network_error "" \
                "$(t "连不上 Disney+" "Could not reach Disney+")" "$evidence"
        else
            set_result unknown "$locale_region" \
                "$(t "设备接口无响应" "Device endpoint did not respond")" "$evidence"
        fi
        return
    fi
    if [ "$FETCH_CODE" = "403" ] || contains_fixed "$FETCH_BODY" '403 ERROR'; then
        set_result blocked "$locale_region" \
            "$(t "Disney+ 拒绝了这个 IP" "Disney+ rejected this IP")" "$evidence"
        return
    fi
    local assertion
    assertion=$(extract_first "$FETCH_BODY" '"assertion":"([^"]*)"')
    if [ -z "$assertion" ]; then
        set_result unknown "$locale_region" \
            "$(t "设备接口返回异常" "Unexpected device endpoint response")" "$evidence"
        return
    fi

    local assertion_enc
    assertion_enc=$(printf '%s' "$assertion" \
        | sed -e 's/%/%25/g' -e 's/+/%2B/g' -e 's#/#%2F#g' -e 's/=/%3D/g' -e 's/&/%26/g')
    local form="grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Atoken-exchange&latitude=0&longitude=0&platform=browser&subject_token=$assertion_enc&subject_token_type=urn%3Abamtech%3Aparams%3Aoauth%3Atoken-type%3Adevice"
    fetch disney-token POST "https://disney.api.edge.bamgrid.com/token" \
        "$form" "application/x-www-form-urlencoded" "Bearer $DISNEY_CLIENT_AUTH"
    evidence="$evidence; token HTTP $FETCH_CODE"
    if [ "$FETCH_EXIT" -ne 0 ] || [ "$FETCH_CODE" = "000" ]; then
        set_result network_error "" \
            "$(t "连不上 Disney+ 令牌接口" "Could not reach the Disney+ token endpoint")" "$evidence"
        return
    fi
    if contains_fixed "$FETCH_BODY" 'forbidden-location'; then
        if [ "$home_preview" -eq 1 ]; then
            set_result unsupported "$locale_region" \
                "$(t "Disney+ 未在该地区提供服务" "Disney+ is not offered in this region")" \
                "$evidence forbidden-location"
        else
            set_result blocked "$locale_region" \
                "$(t "Disney+ 拒绝了这个 IP（forbidden-location）" "Disney+ rejected this IP (forbidden-location)")" \
                "$evidence forbidden-location"
        fi
        return
    fi
    if ! contains "$FETCH_BODY" '"(refresh_token|access_token)"'; then
        set_result unknown "$locale_region" \
            "$(t "令牌接口返回异常" "Unexpected token endpoint response")" "$evidence"
        return
    fi

    # Session region from the device GraphQL endpoint.
    local gql='{"query":"mutation registerDevice($input: RegisterDeviceInput!) { registerDevice(registerDevice: $input) { grant { grantType assertion } } }","variables":{"input":{"deviceFamily":"browser","applicationRuntime":"chrome","deviceProfile":"windows","deviceLanguage":"en","attributes":{"osDeviceIds":[],"manufacturer":"microsoft","model":null,"operatingSystem":"windows","operatingSystemVersion":"10.0","browserName":"chrome","browserVersion":"131.0.0.0"}}}}'
    fetch disney-graphql POST "https://disney.api.edge.bamgrid.com/graph/v1/device/graphql" \
        "$gql" "application/json" "$DISNEY_CLIENT_AUTH"
    local region supported
    region=$(extract_first "$FETCH_BODY" '"countryCode":"([A-Z][A-Z])"')
    supported=$(extract_bool "$FETCH_BODY" inSupportedLocation)
    evidence="$evidence; graphql HTTP $FETCH_CODE region=${region:-?} supported=${supported:-?}"
    region="${region:-$locale_region}"

    if [ "$supported" = "false" ]; then
        set_result limited "$region" \
            "$(t "该地区尚未正式开通" "Not officially launched in this region yet")" "$evidence"
    elif [ "$home_preview" -eq 1 ] && [ "$region" != "JP" ] && [ "$supported" != "true" ]; then
        set_result unknown "$region" \
            "$(t "接口与首页结果不一致" "API and homepage disagree")" "$evidence"
    else
        set_result unlocked "$region" \
            "$(t "Disney+ 接口确认地区可用" "Disney+ API confirms this region")" "$evidence"
    fi
}

# --- YouTube Premium -------------------------------------------------------
check_youtube() {
    fetch youtube-premium GET "https://www.youtube.com/premium"
    local evidence="premium HTTP $FETCH_CODE $(safe_url "$FETCH_URL")"
    if [ "$FETCH_EXIT" -ne 0 ] || [ "$FETCH_CODE" = "000" ]; then
        set_result network_error "" \
            "$(t "连不上 YouTube" "Could not reach YouTube")" "$evidence"
        return
    fi
    if contains_fixed "$FETCH_BODY" 'www.google.cn'; then
        set_result unsupported "CN" \
            "$(t "YouTube 识别为中国大陆" "YouTube sees this IP as mainland China")" "$evidence"
        return
    fi
    local region
    region=$(extract_first "$FETCH_BODY" '"INNERTUBE_CONTEXT_GL":"([A-Z][A-Z])"')
    if [ -z "$region" ]; then
        region=$(extract_first "$FETCH_BODY" '"contentRegion":"([A-Z][A-Z])"')
    fi
    if [ -z "$region" ]; then
        region=$(extract_first "$FETCH_BODY" '"countryCode":"([A-Z][A-Z])"')
    fi
    if contains "$FETCH_BODY" 'Premium is not available in your country|not available in your country'; then
        # The page falls back to GL=US when it cannot place the IP, yet
        # still says Premium is unavailable. US has Premium, so that
        # region is a default, not a detection; show the exit region.
        if [ "$region" = "US" ] && [ -n "$EXIT_REGION" ] && [ "$EXIT_REGION" != "US" ]; then
            region="$EXIT_REGION"
        fi
        set_result unsupported "$region" \
            "$(t "该地区没有 YouTube Premium" "YouTube Premium is not offered in this region")" \
            "$evidence not-available"
        return
    fi
    if contains "$FETCH_BODY" 'ad-free|background play'; then
        set_result unlocked "${region:-$EXIT_REGION}" \
            "$(t "Premium 页面正常展示" "Premium page is offered")" "$evidence"
        return
    fi
    set_result unknown "$region" \
        "$(t "页面缺少判定标记" "No deciding marker on the page")" "$evidence"
}

# --- Prime Video -----------------------------------------------------------
check_prime() {
    fetch prime-home GET "https://www.primevideo.com/"
    local evidence="home HTTP $FETCH_CODE $(safe_url "$FETCH_URL")"
    if [ "$FETCH_EXIT" -ne 0 ] || [ "$FETCH_CODE" = "000" ]; then
        set_result network_error "" \
            "$(t "连不上 Prime Video" "Could not reach Prime Video")" "$evidence"
        return
    fi
    if contains "$FETCH_BODY" 'unauthorized AI agent|automated access to Amazon'; then
        set_result challenge "$EXIT_REGION" \
            "$(t "被 Amazon 风控拦截，浏览器里可能能用" "Stopped by Amazon bot protection; may work in a browser")" \
            "$evidence bot-protection"
        return
    fi
    local region restricted
    region=$(extract_first "$FETCH_BODY" '"currentTerritory":"([A-Z][A-Z])"')
    restricted=$(extract_bool "$FETCH_BODY" isServiceRestricted)
    if [ "$restricted" = "true" ] \
        || { [ -z "$region" ] && contains "$FETCH_BODY" 'not available in your (country|region)|service is not available'; }; then
        set_result unsupported "$region" \
            "$(t "Prime Video 未在该地区提供服务" "Prime Video is not offered in this region")" \
            "$evidence restricted"
        return
    fi
    if [ -n "$region" ]; then
        set_result unlocked "$region" \
            "$(t "Prime Video 分配了地区片库" "Prime Video assigned a regional catalog")" \
            "$evidence territory=$region"
        return
    fi
    if [ "$FETCH_CODE" = "403" ]; then
        set_result challenge "$EXIT_REGION" \
            "$(t "被 Prime Video 风控拦截，浏览器里可能能用" "Stopped by Prime Video bot protection; may work in a browser")" "$evidence"
        return
    fi
    set_result unknown "" \
        "$(t "页面缺少地区标记" "No region marker on the page")" "$evidence"
}

# --- ChatGPT ---------------------------------------------------------------
# Web entry, the iOS entry OpenAI uses for region/ISP verdicts, and the
# Cloudflare trace for the region OpenAI's edge sees.
check_chatgpt() {
    fetch chatgpt-web GET "https://chatgpt.com/"
    local web_code="$FETCH_CODE" web_exit="$FETCH_EXIT" web_url="$FETCH_URL"
    local web_body="$FETCH_BODY"
    local evidence="web HTTP $web_code $(safe_url "$web_url")"

    fetch chatgpt-ios GET "https://ios.chat.openai.com/"
    local ios_code="$FETCH_CODE" ios_exit="$FETCH_EXIT"
    evidence="$evidence; ios HTTP $ios_code"

    fetch chatgpt-trace GET "https://chatgpt.com/cdn-cgi/trace"
    local region
    region=$(sed -n 's/^loc=\([A-Z][A-Z]\)$/\1/p' "$FETCH_BODY" | head -n 1)
    region="${region:-$EXIT_REGION}"
    evidence="$evidence; trace loc=${region:-?}"

    if [ "$web_exit" -ne 0 ] && [ "$ios_exit" -ne 0 ]; then
        set_result network_error "" \
            "$(t "连不上 ChatGPT" "Could not reach ChatGPT")" "$evidence"
        return
    fi
    if contains_fixed "$TMPDIR_WORK/chatgpt-ios.body" 'unsupported_country_region_territory' \
        || contains "$web_body" 'unsupported_country|not available in your country'; then
        set_result unsupported "$region" \
            "$(t "OpenAI 不支持该地区" "OpenAI does not support this region")" \
            "$evidence unsupported-country"
        return
    fi
    local isp_block=0
    if contains "$TMPDIR_WORK/chatgpt-ios.body" 'cf_details.*[(][12][)]|disallowed ISP'; then
        isp_block=1
    fi
    if [ "$web_code" = "403" ] || contains "$web_body" 'just a moment|attention required'; then
        set_result challenge "$region" \
            "$(t "被 Cloudflare 风控拦截，浏览器里可能能用" "Stopped by a Cloudflare challenge; may work in a browser")" "$evidence"
        return
    fi
    if contains_fixed "$TMPDIR_WORK/chatgpt-ios.body" 'blocked_why_headline'; then
        if [ "$web_code" = "200" ]; then
            set_result limited "$region" \
                "$(t "仅网页可用，App 被拒" "Web only, app entry rejected")" \
                "$evidence app-blocked"
        else
            set_result blocked "$region" \
                "$(t "OpenAI 拒绝了这个 IP" "OpenAI rejected this IP")" \
                "$evidence app-blocked"
        fi
        return
    fi
    if [ "$web_code" = "200" ]; then
        if [ "$isp_block" -eq 1 ]; then
            set_result limited "$region" \
                "$(t "仅网页可用，ISP 被 OpenAI 拒绝" "Web only, ISP rejected by OpenAI")" \
                "$evidence disallowed-isp"
        else
            set_result unlocked "$region" \
                "$(t "网页入口可用" "Web entry works")" "$evidence"
        fi
        return
    fi
    set_result unknown "$region" \
        "$(t "入口返回异常" "Unexpected entry response")" "$evidence"
}

# --- Gemini ----------------------------------------------------------------
# The Gemini page embeds an availability flag and the country it sees. The
# flag is missing from some responses (verified 2026-12-22), so when it is
# absent the fallback is the reported country plus a normal landing page:
# the web app is offered almost everywhere except a short list of countries.
check_gemini() {
    fetch gemini-home GET "https://gemini.google.com/"
    local home_body="$FETCH_BODY"
    local evidence="home HTTP $FETCH_CODE $(safe_url "$FETCH_URL")"
    if [ "$FETCH_EXIT" -ne 0 ] || [ "$FETCH_CODE" = "000" ]; then
        set_result network_error "" \
            "$(t "连不上 Gemini" "Could not reach Gemini")" "$evidence"
        return
    fi
    local region3
    region3=$(extract_first "$FETCH_BODY" ',2,1,200,"([A-Z][A-Z][A-Z])"')
    region3=$(alpha3_to_alpha2 "$region3")
    if contains "$FETCH_BODY" "isn.t available in your country|not available in your country|isn.t currently supported in your country"; then
        set_result unsupported "$region3" \
            "$(t "Gemini 未在该地区提供服务" "Gemini is not offered in this region")" \
            "$evidence not-available"
        return
    fi
    if contains_fixed "$FETCH_BODY" '45631641,null,true'; then
        set_result unlocked "$region3" \
            "$(t "Gemini 页面确认可用" "Gemini page confirms availability")" \
            "$evidence availability-flag"
        return
    fi
    if [ "$FETCH_CODE" = "403" ]; then
        set_result challenge "${region3:-$EXIT_REGION}" \
            "$(t "被 Google 风控拦截，浏览器里可能能用" "Stopped by Google bot protection; may work in a browser")" "$evidence"
        return
    fi
    case "$region3" in
        CN|AF|BY|CU|IR|KP|RU|SY)
            # Countries where the Gemini web app is not offered to personal
            # accounts, even when the page carries no explicit text.
            set_result unsupported "$region3" \
                "$(t "Gemini 未在该地区提供服务" "Gemini is not offered in this region")" \
                "$evidence region=$region3"
            return
            ;;
    esac
    # The availability flag is missing from some responses. The /app entry
    # sometimes still carries it, so check there before giving up.
    fetch gemini-app GET "https://gemini.google.com/app?hl=en"
    evidence="$evidence; app HTTP $FETCH_CODE $(safe_url "$FETCH_URL")"
    if [ "$FETCH_EXIT" -eq 0 ] && contains_fixed "$FETCH_BODY" '45631641,null,true'; then
        set_result unlocked "$region3" \
            "$(t "Gemini 页面确认可用" "Gemini page confirms availability")" \
            "$evidence availability-flag"
        return
    fi
    if [ "$FETCH_EXIT" -eq 0 ] && contains "$FETCH_BODY" "isn.t available in your country|not available in your country|isn.t currently supported in your country"; then
        set_result unsupported "$region3" \
            "$(t "Gemini 未在该地区提供服务" "Gemini is not offered in this region")" \
            "$evidence not-available"
        return
    fi
    if [ -n "$region3" ] && { contains_fixed "$home_body" 'Meet Gemini' || contains_fixed "$FETCH_BODY" 'Meet Gemini'; }; then
        set_result unlocked "$region3" \
            "$(t "Gemini 页面正常，地区在支持范围" "Normal Gemini page, region is supported")" \
            "$evidence region=$region3 landing-page"
        return
    fi
    set_result unknown "$region3" \
        "$(t "页面缺少判定标记" "No deciding marker on the page")" "$evidence"
}

# --- Claude ----------------------------------------------------------------
# Unsupported regions are redirected to Anthropic's unavailable page.
# Claude does not report a region, so the exit region is shown instead.
check_claude() {
    fetch claude-home GET "https://claude.ai/"
    local code="$FETCH_CODE" url="$FETCH_URL" exit_code="$FETCH_EXIT"
    local evidence="home HTTP $code $(safe_url "$url")"
    if [ "$exit_code" -ne 0 ] || [ "$code" = "000" ]; then
        set_result network_error "" \
            "$(t "连不上 Claude" "Could not reach Claude")" "$evidence"
        return
    fi
    case "$url" in
        *app-unavailable-in-region*)
            set_result unsupported "$EXIT_REGION" \
                "$(t "Claude 未在该地区提供服务" "Claude is not offered in this region")" \
                "$evidence unavailable-redirect"
            return ;;
    esac
    if [ "$code" = "403" ] || contains "$FETCH_BODY" 'just a moment|attention required'; then
        set_result challenge "$EXIT_REGION" \
            "$(t "被风控拦截，过验证后可能能用" "Stopped by a challenge; may work after verification")" \
            "$evidence"
        return
    fi
    if [ "$code" = "200" ] && contains "$FETCH_BODY" 'claude'; then
        set_result unlocked "$EXIT_REGION" \
            "$(t "Claude 页面正常打开（地区为出口 IP 地区）" "Claude loads normally (region is the exit IP region)")" \
            "$evidence"
        return
    fi
    set_result unknown "$EXIT_REGION" \
        "$(t "页面返回异常" "Unexpected page response")" "$evidence"
}

# --- Muse (experimental) ---------------------------------------------------
# muse.ai loads from almost anywhere; the real gate is the account region
# at sign-in. This check therefore reports whether the exit region is on the
# launch list and whether the site is reachable. It cannot confirm that a
# given account can sign in.
check_muse() {
    fetch muse-home GET "https://muse.ai/"
    local code="$FETCH_CODE" url="$FETCH_URL" exit_code="$FETCH_EXIT"
    local evidence="home HTTP $code $(safe_url "$url")"
    if [ "$exit_code" -ne 0 ] || [ "$code" = "000" ]; then
        set_result network_error "" \
            "$(t "连不上 muse.ai" "Could not reach muse.ai")" "$evidence"
        return
    fi
    if contains "$FETCH_BODY" "isn.t available in your country|not available in your country or region|unavailable in your region"; then
        set_result unsupported "$EXIT_REGION" \
            "$(t "Muse 提示该地区不可用（实验性）" "Muse reports this region as unavailable (experimental)")" \
            "$evidence unavailable-marker"
        return
    fi
    local launched=0
    case " $MUSE_REGIONS " in
        *" $EXIT_REGION "*) launched=1 ;;
    esac
    if [ "$launched" -eq 1 ] && { [ "$code" = "403" ] || contains "$FETCH_BODY" 'just a moment|attention required'; }; then
        set_result challenge "$EXIT_REGION" \
            "$(t "出口地区已上线，但被风控拦截（实验性）" "Exit region has launched but the site challenged this IP (experimental)")" \
            "$evidence launch-list"
    elif [ "$launched" -eq 1 ] && [ "$code" = "200" ]; then
        set_result reachable "$EXIT_REGION" \
            "$(t "出口地区已上线，网页可达；账号地区仍以登录为准（实验性）" "Exit region has launched and the site loads; account region still decides sign-in (experimental)")" \
            "$evidence launch-list"
    elif [ "$launched" -eq 0 ] && [ -n "$EXIT_REGION" ]; then
        set_result unsupported "$EXIT_REGION" \
            "$(t "出口地区不在 Muse 已上线名单（实验性）" "Exit region is not on the Muse launch list (experimental)")" \
            "$evidence launch-list"
    else
        set_result unknown "$EXIT_REGION" \
            "$(t "无法确认出口地区（实验性）" "Exit region unconfirmed (experimental)")" \
            "$evidence"
    fi
}

# ---------------------------------------------------------------------------
# Runner
# ---------------------------------------------------------------------------

CURRENT_FAMILY=""
EXIT_IP=""; EXIT_REGION=""

# get_exit_info: fills EXIT_IP / EXIT_REGION for CURRENT_FAMILY.
# Returns non-zero when this family has no connectivity at all.
get_exit_info() {
    EXIT_IP=""; EXIT_REGION=""
    fetch "exit-$CURRENT_FAMILY" GET "https://www.cloudflare.com/cdn-cgi/trace"
    if [ "$FETCH_EXIT" -eq 0 ] && [ "$FETCH_CODE" = "200" ]; then
        EXIT_IP=$(sed -n 's/^ip=//p' "$FETCH_BODY" | head -n 1)
        EXIT_REGION=$(sed -n 's/^loc=\([A-Z][A-Z]\)$/\1/p' "$FETCH_BODY" | head -n 1)
    fi
    if [ -z "$EXIT_IP" ]; then
        fetch "exit-ip-$CURRENT_FAMILY" GET "https://api64.ipify.org"
        if [ "$FETCH_EXIT" -eq 0 ] && [ "$FETCH_CODE" = "200" ]; then
            EXIT_IP=$(head -n 1 "$FETCH_BODY" | tr -d ' \r\n')
        fi
    fi
    [ -n "$EXIT_IP" ]
}

run_checker() {
    case "$1" in
        netflix) check_netflix ;;
        disney)  check_disney ;;
        youtube) check_youtube ;;
        prime)   check_prime ;;
        chatgpt) check_chatgpt ;;
        gemini)  check_gemini ;;
        claude)  check_claude ;;
        muse)    check_muse ;;
    esac
}

# Results for the family currently being printed.
R_SERVICE=""; R_STATUS=""; R_REGION=""; R_DETAIL=""; R_EVIDENCE=""
RESULT_COUNT=0

record_result() { # service
    RESULT_COUNT=$((RESULT_COUNT + 1))
    eval "R_SERVICE_$RESULT_COUNT=\$1"
    eval "R_STATUS_$RESULT_COUNT=\$RES_STATUS"
    eval "R_REGION_$RESULT_COUNT=\$RES_REGION"
    eval "R_DETAIL_$RESULT_COUNT=\$RES_DETAIL"
    eval "R_EVIDENCE_$RESULT_COUNT=\$RES_EVIDENCE"
}

get_field() { # prefix index
    eval "printf '%s' \"\${$1_$2:-}\""
}

family_label() {
    case "$1" in
        4) printf 'IPv4' ;;
        6) printf 'IPv6' ;;
        *) t "代理出口" "Proxy exit" ;;
    esac
}

# Short human-readable evidence for --verbose. No URLs, no probe internals;
# the full evidence string stays in JSON output for issue reports.
verbose_evidence() { # service status region evidence
    local svc="$1" status="$2" region="$3" evidence="$4"
    case "$svc:$status" in
        netflix:unlocked)  t "非自制剧可用" "Licensed titles available" ;;
        netflix:limited)   t "非自制剧不可用，自制剧可用" "Licensed titles unavailable, originals available" ;;
        netflix:unsupported) t "自制剧也不可用" "Even originals unavailable" ;;
        netflix:blocked)   t "Netflix 返回封锁页" "Netflix returned a block page" ;;
        disney:unlocked)   t "接口确认 region=$region" "API confirms region=$region" ;;
        disney:limited)    t "接口 region=$region，未正式开通" "API region=$region, not officially launched" ;;
        disney:blocked)    t "接口拒绝 forbidden-location" "API rejected: forbidden-location" ;;
        disney:unsupported) t "该地区未开通" "Not launched in this region" ;;
        youtube:unlocked)  t "Premium 页面正常，地区 $region" "Premium page normal, region $region" ;;
        youtube:unsupported)
            if [ "$region" = "CN" ]; then
                t "YouTube 识别为中国大陆" "YouTube sees this exit as mainland China"
            else
                t "该地区没有 Premium" "Premium not offered in this region"
            fi ;;
        prime:unlocked)    t "片库地区 $region" "Catalog region $region" ;;
        prime:challenge|prime:blocked)
            case "$evidence" in
                *bot-protection*) t "Amazon 风控拦截" "Stopped by Amazon bot protection" ;;
                *) t "Prime Video 返回 403" "Prime Video returned 403" ;;
            esac ;;
        prime:unsupported) t "该地区未开通" "Not launched in this region" ;;
        chatgpt:unlocked)  t "网页可用，地区 $region" "Web entry works, region $region" ;;
        chatgpt:limited)   t "网页可用，App 入口受限" "Web works, app entry restricted" ;;
        chatgpt:unsupported) t "OpenAI 不支持该地区" "OpenAI does not support this region" ;;
        chatgpt:challenge) t "风控拦截，过验证后可能能用" "Stopped by a challenge; may work after verification" ;;
        gemini:unlocked)   t "首页正常，地区 $region" "Normal homepage, region $region" ;;
        gemini:unsupported) t "地区 $region 不支持" "Region $region not supported" ;;
        gemini:challenge)  t "被 Google 风控拦截，过验证后可能能用" "Stopped by Google bot protection; may work after verification" ;;
        claude:unlocked)   t "首页正常" "Homepage loads normally" ;;
        claude:unsupported) t "跳转地区不支持页" "Redirected to unavailable-region page" ;;
        claude:challenge)  t "首页被风控拦截，过验证后可能能用" "Homepage challenged; may work after verification" ;;
        muse:reachable)    t "地区 $region 已上线，网页可达" "Region $region launched, site loads" ;;
        muse:unsupported)  t "地区 $region 未上线" "Region $region not launched" ;;
        muse:challenge)    t "地区 $region 已上线，网页被风控拦截" "Region $region launched, site challenged this IP" ;;
        *:network_error)   t "连不上服务" "Could not reach the service" ;;
        *:unknown)         t "探针结果不一致" "Probes disagree" ;;
        *)                 printf '%s' "$evidence" ;;
    esac
}

print_table() { # family
    local fam="$1" i svc status region detail evidence color label suffix
    printf '\n%s%s%s  %s' "$C_BOLD" "$(family_label "$fam")" "$C_OFF" \
        "$(t "出口" "Exit")"
    if [ -n "$EXIT_IP" ]; then
        printf ' %s' "$EXIT_IP"
        if [ -n "$EXIT_REGION" ]; then printf ' (%s)' "$EXIT_REGION"; fi
    else
        printf ' %s' "$(t "未知" "unknown")"
    fi
    printf '\n'
    i=1
    while [ "$i" -le "$RESULT_COUNT" ]; do
        svc=$(get_field R_SERVICE "$i")
        status=$(get_field R_STATUS "$i")
        region=$(get_field R_REGION "$i")
        detail=$(get_field R_DETAIL "$i")
        evidence=$(get_field R_EVIDENCE "$i")
        color=$(status_color "$status")
        label=$(status_label "$status")
        # One short line per service. Detail only where it adds information:
        # Detail only where it adds information: limited and unknown.
        suffix=""
        case "$status" in
            reachable)
                if [ -n "$region" ]; then
                    suffix=" ($region$(t "，实验性" ", experimental"))"
                else
                    suffix=" ($(t "实验性" "experimental"))"
                fi
                ;;
            limited|unknown)
                [ -n "$region" ] && suffix=" ($region)"
                [ -n "$detail" ] && suffix="$suffix $detail"
                ;;
            blocked)
                case "$detail" in
                    *风控*|*challenge*|*Challenge*)
                        suffix=" ($(t "风控拦截" "challenge"))" ;;
                esac
                ;;
            unlocked|unsupported|challenge)
                [ -n "$region" ] && suffix=" ($region)"
                ;;
        esac
        printf '  %-16s %s%s%s%s\n' \
            "$(service_name "$svc")" "$color" "$label" "$suffix" "$C_OFF"
        if [ "$VERBOSE" -eq 1 ]; then
            printf '  %-16s %s%s%s\n' "" "$C_GREY" \
                "$(verbose_evidence "$svc" "$status" "$region" "$evidence")" "$C_OFF"
        fi
        i=$((i + 1))
    done
}

family_json() { # family -> prints one JSON object
    local fam="$1" i svc first=1 fam_name
    case "$fam" in
        4) fam_name="ipv4" ;;
        6) fam_name="ipv6" ;;
        *) fam_name="proxy" ;;
    esac
    printf '{"family":"%s","exit_ip":"%s","exit_region":"%s","results":[' \
        "$fam_name" \
        "$(json_escape "$EXIT_IP")" \
        "$(json_escape "$EXIT_REGION")"
    i=1
    while [ "$i" -le "$RESULT_COUNT" ]; do
        svc=$(get_field R_SERVICE "$i")
        [ "$first" -eq 1 ] || printf ','
        first=0
        printf '{"service":"%s","name":"%s","status":"%s","region":"%s","detail":"%s","evidence":"%s"}' \
            "$(json_escape "$svc")" \
            "$(json_escape "$(service_name "$svc")")" \
            "$(json_escape "$(get_field R_STATUS "$i")")" \
            "$(json_escape "$(get_field R_REGION "$i")")" \
            "$(json_escape "$(get_field R_DETAIL "$i")")" \
            "$(json_escape "$(get_field R_EVIDENCE "$i")")"
        i=$((i + 1))
    done
    printf ']}'
}

JSON_PARTS=""
ANY_FAMILY=0

run_family() { # family ("" means proxy exit / default route)
    CURRENT_FAMILY="$1"
    if ! get_exit_info; then
        # In auto mode a family without connectivity is simply skipped.
        # When the user asked for it explicitly, still run the checks so
        # every service reports its own network error.
        if [ -z "$FAMILY" ] && [ -z "$PROXY" ]; then
            return 1
        fi
        if [ -z "$FAMILY" ] && [ -n "$PROXY" ] && [ -n "$1" ]; then
            return 1
        fi
    fi
    ANY_FAMILY=1
    RESULT_COUNT=0
    local svc result_file
    # Services are independent; run them in parallel and collect the
    # results in the fixed display order.
    for svc in $SERVICES; do
        (
            RES_STATUS="unknown"; RES_REGION=""; RES_DETAIL=""; RES_EVIDENCE=""
            run_checker "$svc"
            printf '%s\n%s\n%s\n%s\n' \
                "$RES_STATUS" "$RES_REGION" "$RES_DETAIL" "$RES_EVIDENCE" \
                > "$TMPDIR_WORK/result-$CURRENT_FAMILY-$svc.txt"
        ) &
    done
    wait
    for svc in $SERVICES; do
        result_file="$TMPDIR_WORK/result-$CURRENT_FAMILY-$svc.txt"
        RES_STATUS="unknown"; RES_REGION=""
        RES_DETAIL="$(t "探针结果不一致" "Probes disagree")"; RES_EVIDENCE=""
        if [ -f "$result_file" ]; then
            {
                IFS= read -r RES_STATUS
                IFS= read -r RES_REGION
                IFS= read -r RES_DETAIL
                IFS= read -r RES_EVIDENCE
            } < "$result_file"
        fi
        record_result "$svc"
    done
    if [ "$JSON" -eq 1 ]; then
        local part
        part=$(family_json "$1")
        JSON_PARTS="${JSON_PARTS:+$JSON_PARTS,}$part"
    else
        print_table "$1"
    fi
    return 0
}

main() {
    if [ "$JSON" -eq 0 ]; then
        printf '%sUnlockCheck %s%s  %s\n' "$C_BOLD" "$VERSION" "$C_OFF" \
            "$(t "流媒体与 AI 解锁检测" "Streaming and AI unlock checker")"
        if [ -n "$PROXY" ]; then
            printf '%s%s: %s%s\n' "$C_GREY" "$(t "代理" "Proxy")" \
                "$(safe_url "$PROXY")" "$C_OFF"
        fi
    fi

    if [ -n "$FAMILY" ]; then
        run_family "$FAMILY"
    elif [ -n "$PROXY" ]; then
        run_family ""
    else
        run_family 4
        run_family 6
    fi

    if [ "$ANY_FAMILY" -eq 0 ]; then
        if [ "$JSON" -eq 1 ]; then
            printf '{"tool":"UnlockCheck","version":"%s","families":[],"error":"no connectivity"}\n' "$VERSION"
        else
            printf '\n%s\n' "$(t "没有可用的网络连接，IPv4 和 IPv6 都连不上。" \
                "No connectivity: neither IPv4 nor IPv6 could reach the internet.")"
        fi
        exit 1
    fi

    if [ "$JSON" -eq 1 ]; then
        printf '{"tool":"UnlockCheck","version":"%s","families":[%s]}\n' \
            "$VERSION" "$JSON_PARTS"
    fi
}

main
