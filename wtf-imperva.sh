#!/bin/bash

# Imperva X-Iinfo Header Decoder
# Usage: ./wtf-imperva.sh <url> [--show-body]
#    or: ./wtf-imperva.sh --parse-header "X-Iinfo-header-value"

if [ $# -eq 0 ]; then
    echo "Usage: $0 <url> [--show-body] [--show-header]"
    echo "   or: $0 --parse-header \"X-Iinfo-header-value\""
    echo ""
    echo "Examples:"
    echo "  $0 https://example.com"
    echo "  $0 https://example.com --show-body"
    echo "  $0 https://example.com --show-header"
    echo "  $0 --parse-header \"13-93250135-93234797 2CNN RT(1758777477663 60) q(0 0 0 -1) r(0 0)\""
    echo ""
    echo "Options:"
    echo "  --show-body          Display response body to check for blocking/captcha pages"
    echo "  --show-header        Display Imperva and caching-related HTTP headers"
    echo "  --parse-header       Parse X-Iinfo header directly (copy from Chrome DevTools)"
    exit 1
fi

PARSE_MODE=false
URL=""
SHOW_BODY=false
SHOW_HEADERS=false
XIINFO_RAW=""

# Parse arguments
if [ "$1" = "--parse-header" ]; then
    PARSE_MODE=true
    XIINFO_RAW="$2"
    if [ -z "$XIINFO_RAW" ]; then
        echo "❌ Error: --parse-header requires a header value"
        echo "Example: $0 --parse-header \"13-93250135-93234797 2CNN RT(1758777477663 60) q(0 0 0 -1) r(0 0)\""
        exit 1
    fi
else
    URL="$1"
    # Parse remaining arguments
    for arg in "$@"; do
        case $arg in
            --show-body)
                SHOW_BODY=true
                ;;
            --show-header)
                SHOW_HEADERS=true
                ;;
        esac
    done
fi

# Function to filter and normalize headers
filter_and_normalize_headers() {
    echo "$1" | grep -iE "(x-iinfo|x-cdn|cache-control|vary|content-encoding|expires|etag|age):" | sed 's/^< //' | \
        sed 's/^vary:/Vary:/' | \
        sed 's/^cache-control:/Cache-Control:/' | \
        sed 's/^expires:/Expires:/' | \
        sed 's/^etag:/ETag:/' | \
        sed 's/^x-cdn:/X-CDN:/' | \
        sed 's/^x-iinfo:/X-Iinfo:/' | \
        sed 's/^content-encoding:/Content-Encoding:/' | \
        sed 's/^age:/Age:/'
}

# Function to explain Cache-Control directive
explain_cache_control_directive() {
    case "$1" in
        public) echo "Can be cached by browsers and CDNs" ;;
        private) echo "Only browser can cache, not CDNs" ;;
        no-cache) echo "Must revalidate with server before using cache" ;;
        no-store) echo "Must not be cached anywhere" ;;
        no-transform) echo "Content must not be modified by proxies" ;;
        must-revalidate) echo "Must check with server when cache expires" ;;
        proxy-revalidate) echo "Proxies must revalidate when cache expires" ;;
        immutable) echo "Content will never change, safe to cache forever" ;;
        stale-while-revalidate=*) echo "Can serve stale content while fetching fresh copy" ;;
        stale-if-error=*) echo "Can serve stale content if server errors occur" ;;
        max-age=*) 
            local seconds=$(echo "$1" | cut -d'=' -f2)
            echo "Cache for $seconds seconds ($(($seconds / 60)) minutes)"
            ;;
        s-maxage=*)
            local seconds=$(echo "$1" | cut -d'=' -f2)
            echo "CDN/proxy cache for $seconds seconds ($(($seconds / 60)) minutes)"
            ;;
        *) echo "$1" ;;
    esac
}

# Function to decode connection status (first character)
decode_connection_status() {
    case "$1" in
        "N"|"n") echo "❌ Made a brand new connection to your website's server" ;;
        "E"|"e") echo "✅ Reused an existing connection to your website's server (faster)" ;;
        "F"|"f") echo "✅ Used a fresh connection from Imperva's connection pool" ;;
        "P"|"S"|"p"|"s") echo "✅ Reused a connection from Imperva's connection pool (faster)" ;;
        "0") echo "✅ Didn't need to connect to your server at all (served from cache)" ;;
        "2") echo "✅ Served from Imperva's local cache server closest to the visitor" ;;
        "3") echo "✅ Served from Imperva's specialized high-performance cache layer" ;;
        "X"|"x") echo "❓ Unknown connection method" ;;
        *) echo "Unknown connection type: $1" ;;
    esac
}

# Function to decode cache status (second character)
decode_cache_status() {
    case "$1" in
        "C") echo "✅ Content was fresh and ready in cache (fastest delivery)" ;;
        "c") echo "✅ Content was a bit old, so serving cached version while getting fresh copy" ;;
        "V"|"v") echo "✅ Content checked with your server first to make sure it was still current" ;;
        "N"|"n") echo "❌ Had to get fresh content directly from your website's server" ;;
        *) echo "Unknown cache result: $1" ;;
    esac
}

# Function to decode compression status (third character)
decode_compression_status() {
    case "$1" in
        "Y"|"y") echo "✅ Content was squeezed smaller to load faster and use less data" ;;
        "N"|"n") echo "❌ Content sent at full size (takes longer to load)" ;;
        *) echo "Unknown compression setting: $1" ;;
    esac
}

# Function to decode pre-pool status (fourth character)
decode_prepool_status() {
    case "$1" in
        "Y"|"y") echo "✅ Reused a connection that was kept ready (faster response)" ;;
        "N"|"n") echo "❌ Had to establish a brand new connection (takes a bit longer)" ;;
        *) echo "Unknown connection reuse setting: $1" ;;
    esac
}

if [ "$PARSE_MODE" = true ]; then
    echo "Parsing X-Iinfo header directly: $XIINFO_RAW"
    echo "=========================================="
    XIINFO=$(echo "$XIINFO_RAW" | tr -d ' ')
else
    echo "Fetching X-Iinfo header for: $URL"
    echo "Making 3 requests to find common patterns..."
    echo "============================================"

    # Make 3 requests and collect all headers
    echo "Request 1:"
    RESPONSE_1=$(curl -sv "$URL" 2>&1)
    XIINFO_RAW_1=$(echo "$RESPONSE_1" | grep -i "< x-iinfo" | cut -d':' -f2 | sed 's/^ *//')
    RESPONSE_HEADERS_1=$(echo "$RESPONSE_1" | grep "^< ")
    echo "  $XIINFO_RAW_1"

    echo "Waiting 2 seconds..."
    sleep 2

    echo "Request 2:"
    RESPONSE_2=$(curl -sv "$URL" 2>&1)
    XIINFO_RAW_2=$(echo "$RESPONSE_2" | grep -i "< x-iinfo" | cut -d':' -f2 | sed 's/^ *//')
    RESPONSE_HEADERS_2=$(echo "$RESPONSE_2" | grep "^< ")
    echo "  $XIINFO_RAW_2"

    echo "Waiting 2 seconds..."
    sleep 2

    echo "Request 3:"
    RESPONSE_3=$(curl -sv "$URL" 2>&1)
    XIINFO_RAW_3=$(echo "$RESPONSE_3" | grep -i "< x-iinfo" | cut -d':' -f2 | sed 's/^ *//')
    RESPONSE_HEADERS_3=$(echo "$RESPONSE_3" | grep "^< ")
    echo "  $XIINFO_RAW_3"

    # Extract the 4-character codes from all 3 requests
    XIINFO_1=$(echo "$XIINFO_RAW_1" | tr -d ' ')
    XIINFO_2=$(echo "$XIINFO_RAW_2" | tr -d ' ')
    XIINFO_3=$(echo "$XIINFO_RAW_3" | tr -d ' ')

    # Use the first request for detailed analysis (they should all have same pattern)
    XIINFO_RAW="$XIINFO_RAW_1"
    XIINFO="$XIINFO_1"

    echo ""
    echo "📊 PATTERN ANALYSIS:"
    # Extract codes for comparison
    NNNN_CODE_1=""
    NNNN_CODE_2=""
    NNNN_CODE_3=""

    # Parse each header with simpler logic
    for i in 1 2 3; do
        eval "current_header=\$XIINFO_RAW_$i"
        # Look for space + 4 chars + space pattern first
        if echo "$current_header" | grep -qE ' [A-Za-z0-9pNEFPS023Xsc]{4} '; then
            current_code=$(echo "$current_header" | sed -n 's/.* \([A-Za-z0-9pNEFPS023Xsc]\{4\}\) .*/\1/p')
        else
            # Fallback: look for numbers-numbers-numbers + 4chars before RT/CT
            current_code=$(echo "$current_header" | sed -n 's/^[0-9-]* \([A-Za-z0-9pNEFPS023Xsc]\{4\}\).*/\1/p')
        fi
        eval "NNNN_CODE_$i=\$current_code"
    done

    # Determine which pattern to analyze - use the most common or final pattern
    # Count occurrences of each pattern
    if [ "$NNNN_CODE_1" = "$NNNN_CODE_2" ] && [ "$NNNN_CODE_2" = "$NNNN_CODE_3" ]; then
        echo "✅ All requests show consistent pattern: $NNNN_CODE_1"
        ANALYSIS_CODE="$NNNN_CODE_1"
        ANALYSIS_RAW="$XIINFO_RAW_1"
    elif [ "$NNNN_CODE_2" = "$NNNN_CODE_3" ]; then
        echo "📈 Patterns evolved - using final stable pattern:"
        echo "   Request 1: $NNNN_CODE_1 (initial)"
        echo "   Request 2: $NNNN_CODE_2 (improved)"
        echo "   Request 3: $NNNN_CODE_3 (stable)"
        echo "   → Analyzing the stable pattern: $NNNN_CODE_3"
        ANALYSIS_CODE="$NNNN_CODE_3"
        ANALYSIS_RAW="$XIINFO_RAW_3"
    else
        echo "📈 Patterns vary between requests:"
        echo "   Request 1: $NNNN_CODE_1"
        echo "   Request 2: $NNNN_CODE_2"
        echo "   Request 3: $NNNN_CODE_3"
        echo "   → Analyzing the final request: $NNNN_CODE_3"
        ANALYSIS_CODE="$NNNN_CODE_3"
        ANALYSIS_RAW="$XIINFO_RAW_3"
    fi

    # Use the determined pattern for analysis
    XIINFO_RAW="$ANALYSIS_RAW"
    XIINFO=$(echo "$ANALYSIS_RAW" | tr -d ' ')
    echo ""

    # Display filtered headers if requested
    if [ "$SHOW_HEADERS" = true ]; then
        echo "📋 IMPERVA & CACHING HEADERS"
        echo "============================"

        # Filter for known Imperva and caching headers and normalize case
        FILTERED_HEADERS_1=$(filter_and_normalize_headers "$RESPONSE_HEADERS_1")

        if [ -z "$FILTERED_HEADERS_1" ]; then
            echo "⚠️  No Imperva or caching headers found"
        else
            echo "$FILTERED_HEADERS_1"

            # Filter and normalize headers from requests 2 and 3 for comparison
            FILTERED_HEADERS_2=$(filter_and_normalize_headers "$RESPONSE_HEADERS_2")
            FILTERED_HEADERS_3=$(filter_and_normalize_headers "$RESPONSE_HEADERS_3")

            # Check if any headers changed across requests
            if [ "$FILTERED_HEADERS_1" != "$FILTERED_HEADERS_2" ] || [ "$FILTERED_HEADERS_2" != "$FILTERED_HEADERS_3" ]; then
                echo ""
                echo "⚠️  Note: Headers changed across requests"
                echo ""
                echo "Analyzed headers from final request:"
                echo "$FILTERED_HEADERS_3"
            fi
            
            # Explain Cache-Control directives
            CACHE_CONTROL=$(echo "$FILTERED_HEADERS_1" | grep "^Cache-Control:" | cut -d':' -f2- | sed 's/^ *//;s/\r$//')
            if [ ! -z "$CACHE_CONTROL" ]; then
                echo ""
                echo "📖 CACHE-CONTROL EXPLAINED"
                echo "=========================="
                # Parse directives - split by comma using bash
                OLD_IFS="$IFS"
                IFS=','
                for directive in $CACHE_CONTROL; do
                    # Trim whitespace and carriage returns
                    directive=$(echo "$directive" | sed 's/^ *//;s/ *$//;s/\r$//')
                    if [ ! -z "$directive" ]; then
                        explanation=$(explain_cache_control_directive "$directive")
                        echo "  • $directive: $explanation"
                    fi
                done
                IFS="$OLD_IFS"
            fi
        fi
        echo ""
    fi
fi

if [ -z "$XIINFO" ]; then
    if [ "$PARSE_MODE" = true ]; then
        echo "❌ Invalid or empty X-Iinfo header provided"
        echo "Please provide a valid X-Iinfo header value"
        echo "Example: ./wtf-imperva.sh --parse-header \"13-93250135-93234797 2CNN RT(1758777477663 60) q(0 0 0 -1) r(0 0)\""
        exit 1
    else
        echo "❌ No X-Iinfo header found in response"
        echo "This might not be an Imperva-protected site, or the header might be missing"
        echo ""
        echo "🔍 DEBUG INFO:"
        echo "Trying to fetch response headers to debug..."
        curl -sI "$URL" | head -20
        exit 1
    fi
fi

if [ "$SHOW_HEADERS" != true ]; then
    echo "Raw X-Iinfo header: $XIINFO_RAW"
    echo ""
fi

if [ "$SHOW_BODY" = true ] && [ "$PARSE_MODE" = false ]; then
    echo "📄 RESPONSE BODY ANALYSIS"
    echo "========================="
    echo "Fetching response body to check for blocking..."

    # Get the response body using simple curl
    RESPONSE_BODY=$(curl -s "$URL" --compressed)

    # Analyze the response body
    BODY_LENGTH=${#RESPONSE_BODY}
    echo "📊 Response body length: $BODY_LENGTH characters"

    # Check for common blocking indicators
    if echo "$RESPONSE_BODY" | grep -qi "blocked\|captcha\|access.*denied\|security.*check\|bot.*detected"; then
        echo "🚫 BLOCKING DETECTED: Response contains blocking/captcha indicators"
        echo "   This confirms the request is being treated as automated traffic"
    elif echo "$RESPONSE_BODY" | grep -qi "<!DOCTYPE html\|<html"; then
        echo "✅ Standard HTML response received"
        # Check for expected content
        if echo "$RESPONSE_BODY" | grep -qi "great.*journey\|new.*zealand"; then
            echo "✅ Expected page content detected"
        else
            echo "⚠️  Response doesn't contain expected content - might be different page"
        fi
    else
        echo "⚠️  Response doesn't appear to be standard HTML"
    fi

    # Show first 500 chars of response
    echo ""
    echo "📝 RESPONSE PREVIEW (first 500 characters):"
    echo "============================================="
    echo "$RESPONSE_BODY" | head -c 500
    if [ $BODY_LENGTH -gt 500 ]; then
        echo ""
        echo "... (truncated, full response is $BODY_LENGTH characters)"
    fi
    echo ""
fi

# Extract the NNNN part from the X-Iinfo header
# Formats can vary:
# Format 1: 13-83443079-83425511pNNNRT(175877476425357)q(000-1)r(1616)U6
# Format 2: 7-48141128-48141137 NNNN CT(4 11 0) RT(1758776903573 90) q(0 0 0 -1) r(0 17) U6

# Strategy: Look for a space followed by exactly 4 letters/characters, then a space or CT/RT
NNNN_CODE=""

# First try: look for space + 4 chars + space pattern (format 2)
if echo "$XIINFO_RAW" | grep -qE ' [A-Za-z0-9pNEFPS023Xsc]{4} '; then
    NNNN_CODE=$(echo "$XIINFO_RAW" | sed -n 's/.* \([A-Za-z0-9pNEFPS023Xsc]\{4\}\) .*/\1/p')
fi

# Second try: look for pattern before RT( (format 1, no spaces)
if [ -z "$NNNN_CODE" ] && echo "$XIINFO" | grep -q "RT("; then
    BEFORE_RT=$(echo "$XIINFO" | sed 's/RT(.*//')
    NNNN_CODE=$(echo "$BEFORE_RT" | rev | cut -c1-4 | rev)
fi

# Final fallback
if [ -z "$NNNN_CODE" ]; then
    NNNN_CODE=$(echo "$XIINFO" | sed -n 's/^[0-9-]*\([A-Za-z0-9pNEFPS023Xsc]\{4\}\).*/\1/p')
fi

if [ -z "$NNNN_CODE" ] || [ ${#NNNN_CODE} -ne 4 ]; then
    echo "❌ Unable to parse NNNN code from X-Iinfo header"
    echo "Header format: $XIINFO_RAW"
    echo "Parsed without spaces: $XIINFO"
    echo "Expected 4-character status code"
    exit 1
fi

echo "Status Code: $NNNN_CODE"
echo ""

# Decode each character
CHAR1=$(echo "$NNNN_CODE" | cut -c1)
CHAR2=$(echo "$NNNN_CODE" | cut -c2)
CHAR3=$(echo "$NNNN_CODE" | cut -c3)
CHAR4=$(echo "$NNNN_CODE" | cut -c4)

echo "🔍 WHAT HAPPENED WHEN SOMEONE VISITED YOUR SITE"
echo "================================================"
echo ""
echo "🔗 How Imperva Connected to Your Website (1st char: '$CHAR1'):"
echo "   $(decode_connection_status "$CHAR1")"
echo ""
echo "💾 Was Your Content Already Saved in Imperva's Cache? (2nd char: '$CHAR2'):"
echo "   $(decode_cache_status "$CHAR2")"
echo ""
echo "🗜️  Was Your Content Compressed to Save Bandwidth? (3rd char: '$CHAR3'):"
echo "   $(decode_compression_status "$CHAR3")"
echo ""
echo "🔄 Did Imperva Reuse an Existing Connection? (4th char: '$CHAR4'):"
echo "   $(decode_prepool_status "$CHAR4")"
echo ""

# Provide performance-focused summary
echo "🚀 WHAT THIS MEANS FOR YOUR WEBSITE'S SPEED"
echo "==========================================="

case "$CHAR2" in
    "C") echo "🎯 Excellent: Content delivered super fast from Imperva's cache" ;;
    "c") echo "⚡ Good: Serving cached content quickly while getting fresh copy in background" ;;
    "V") echo "✅ Good: Cached content delivered after confirming it's still current" ;;
    "N") echo "🐌 Slower: Had to get content fresh from your server (but most up-to-date)" ;;
esac

if [ "$CHAR3" = "Y" ]; then
    echo "💨 Content was compressed - saves data and loads faster"
else
    echo "📦 Content not compressed - uses more data and loads slower"
fi

if [ "$CHAR4" = "Y" ] || [ "$CHAR4" = "y" ]; then
    echo "⚡ Reused existing connection - faster response"
else
    echo "🔌 Created new connection - standard speed"
fi
