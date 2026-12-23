#!/usr/bin/env bash
# Fake curl for tests. Emulates only the interface check.sh uses:
#   curl [options] -o <body-file> -w '<fmt>' <url>
# and prints "<http_code>\t<url_effective>".
# The scenario comes from $MOCK_SCENARIO; default is everything unlocked (US).

out_file=""
url=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) out_file="$2"; shift 2 ;;
        -w|-A|-H|-X|--data-raw|--proxy|--max-time|--connect-timeout)
            shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done

scenario="${MOCK_SCENARIO:-all-unlocked}"
code="200"
effective="$url"
body=""
exit_code=0

case "$url" in
    *cloudflare.com/cdn-cgi/trace*)
        if [ "$scenario" = "muse-unsupported" ]; then
            body=$(printf 'ip=203.0.113.10\nloc=CN\n')
        elif [ "$scenario" = "yt-us-default" ]; then
            body=$(printf 'ip=203.0.113.10\nloc=MY\n')
        else
            body=$(printf 'ip=203.0.113.10\nloc=US\n')
        fi
        ;;
    *api64.ipify.org*)
        body="203.0.113.10"
        ;;
    *netflix.com/title/81280792*|*netflix.com/title/70143836*)
        case "$scenario" in
            nf-originals|nf-unsupported)
                body='<html>Oh no! {"isAvailable":false,"requestCountry":{"id":"US","countryName":"United States"}}</html>' ;;
            nf-blocked)
                code="403"; body='<html>Pardon the interruption</html>' ;;
            nf-network)
                code="000"; body=""; exit_code=28 ;;
            *)
                body='<html><meta property="og:video">{"requestCountry":{"id":"US","countryName":"United States"},"requestCountry":{"id":"CN","countryName":"China"}}</html>' ;;
        esac
        ;;
    *netflix.com/title/80018499*)
        case "$scenario" in
            nf-unsupported)
                body='<html>Oh no! {"isAvailable":false,"requestCountry":{"id":"CN","countryName":"China"}}</html>' ;;
            *)
                # Real original probe page: no og:video, isAvailable only.
                body='<html>{"isAvailable":true,"requestCountry":{"id":"US","countryName":"United States"}}</html>' ;;
        esac
        ;;
    *disneyplus.com*)
        case "$scenario" in
            disney-unsupported)
                effective="https://www.disneyplus.com/preview/unavailable"
                body='<html>Disney+ is not available in your region</html>' ;;
            *)
                effective="https://www.disneyplus.com/en-us/home"
                body='<html>Disney+</html>' ;;
        esac
        ;;
    *bamgrid.com/devices*)
        body='{"assertion":"test-assertion"}'
        ;;
    *bamgrid.com/token*)
        case "$scenario" in
            disney-unsupported|disney-blocked)
                code="400"
                body='{"error":"invalid_grant","error_description":"forbidden-location"}' ;;
            *)
                body='{"access_token":"a","refresh_token":"r"}' ;;
        esac
        ;;
    *bamgrid.com/graph*)
        case "$scenario" in
            disney-soon)
                body='{"extensions":{"sdk":{"session":{"location":{"countryCode":"IN","inSupportedLocation":false}}}}}' ;;
            *)
                body='{"extensions":{"sdk":{"session":{"location":{"countryCode":"US","inSupportedLocation":true}}}}}' ;;
        esac
        ;;
    *youtube.com/premium*)
        case "$scenario" in
            yt-unavailable)
                body='<html>{"INNERTUBE_CONTEXT_GL":"XX"} Premium is not available in your country</html>' ;;
            yt-us-default)
                body='<html>{"INNERTUBE_CONTEXT_GL":"US"} Premium is not available in your country</html>' ;;
            yt-cn)
                body='<html>www.google.cn</html>' ;;
            *)
                body='<html>{"INNERTUBE_CONTEXT_GL":"US"} Enjoy ad-free videos</html>' ;;
        esac
        ;;
    *primevideo.com*)
        case "$scenario" in
            prime-restricted)
                body='<html>{"isServiceRestricted":true}</html>' ;;
            prime-blocked)
                body='<html>Continued access by an unauthorized AI agent violates Amazon Conditions of Use</html>' ;;
            prime-403)
                code="403"; body='<html>Forbidden</html>' ;;
            *)
                body='<html>{"currentTerritory":"US","isServiceRestricted":false}</html>' ;;
        esac
        ;;
    *ios.chat.openai.com*)
        case "$scenario" in
            chatgpt-unsupported)
                body='{"error":"unsupported_country_region_territory"}' ;;
            chatgpt-webonly)
                body='{"cf_details":"disallowed ISP (1)"}' ;;
            chatgpt-appblocked)
                body='{"blocked_why_headline":"blocked"}' ;;
            *)
                body='{}' ;;
        esac
        ;;
    *chatgpt.com/cdn-cgi/trace*)
        body=$(printf 'ip=203.0.113.10\nloc=US\n')
        ;;
    *chatgpt.com*)
        body='<html>ChatGPT</html>'
        ;;
    *gemini.google.com*)
        case "$scenario" in
            gemini-403)
                code="403"; body='<html>Forbidden ,2,1,200,"USA"</html>' ;;
            gemini-unavailable)
                body="<html>Gemini isn't available in your country</html>" ;;
            gemini-unknown)
                body='<html>Gemini</html>' ;;
            gemini-cn)
                body='<html>Gemini ,2,1,200,"CHN"</html>' ;;
            gemini-ru)
                body='<html>Meet Gemini ,2,1,200,"RUS"</html>' ;;
            gemini-landing)
                body='<html><title>Google Gemini</title>Meet Gemini ,2,1,200,"USA"</html>' ;;
            gemini-app-flag)
                case "$url" in
                    */app*) body='<html>45631641,null,true ,2,1,200,"USA" ,2,1,200,"CHN"</html>' ;;
                    *) body='<html>Gemini ,2,1,200,"USA"</html>' ;;
                esac ;;
            *)
                body='<html>45631641,null,true ,2,1,200,"USA" ,2,1,200,"CHN"</html>' ;;
        esac
        ;;
    *claude.ai*)
        case "$scenario" in
            claude-unavailable)
                effective="https://www.anthropic.com/app-unavailable-in-region"
                body='<html>Claude is not available</html>' ;;
            claude-challenge)
                code="403"; body='<html>Just a moment...</html>' ;;
            *)
                body='<html>Claude</html>' ;;
        esac
        ;;
    *muse.ai*)
        case "$scenario" in
            muse-challenge) code="403"; body='<html>Just a moment...</html>' ;;
            *) body='<html>Muse by Meta</html>' ;;
        esac
        ;;
    *)
        code="404"; body="mock: unhandled $url"
        ;;
esac

if [ -n "$out_file" ]; then
    printf '%s' "$body" > "$out_file"
fi
printf '%s\t%s' "$code" "$effective"
exit "$exit_code"
