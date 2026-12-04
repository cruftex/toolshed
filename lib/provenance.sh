#!/usr/bin/env bash
# Provenance records (<metadata>/provenance/<tool>.json in `record_metadata_dir`): when, from where and over which TLS
# certificate each release was first verified. Functions only; source after lib/install.sh and lib/records.sh. Needs jq and openssl.
# Each entry (per version and platform) records the first verification time, the checksum source URL, the effective
# download URL, the peer IP and the server's TLS certificate (subject, issuer, serial, validity, SHA-256 fingerprint,
# issuer's fingerprint), read from the download's `.peer` file (`_installer_download`), and the server's relevant
# response headers (`headers`, from its `.headers` file; `provenance_headers`), such as last-modified and the digests
# CDNs add.
# `archive` holds the same details (url, effective_url, peer_ip, tls, headers) for the download of the archive itself,
# when discovery downloaded it rather than finding it cached. The IP is the network peer curl reports, so behind a
# proxy it may be the proxy. Unknown values are null; unobserved headers, TLS details and archives are left out. When
# a verified rediscovery fills in a missing peer or effective URL, its observation time is recorded separately
# (peer_observed_at), likewise for missing headers (headers_observed_at) and a missing archive (archive_observed_at,
# also from `backfill_provenance`); the discovery time never changes.
# Entries with `timestamp_source: cache_mtime` were backfilled from the verified cache file's modification time.
# Entries with `timestamp_source: git_commit` were backfilled from the time of the commit (`timestamp_commit`) that
# first pinned the release's SHA-256, for releases recorded without a discovery time.
# Default versions read discovery times from the artifact tables, not from here.

# jq filter: newest version first (numeric parts, missing parts count as zero, so 25.0.5.1 precedes 25.0.5), then
# platform; keys sorted inside each entry. New releases are thus prepended, so a discovery's diff only adds lines.
_provenance_canonical='to_entries
    | sort_by(.key | split("/") | [(.[0] | split(".") | map(-tonumber) | . + [0, 0, 0, 0, 0] | .[:5]), .[1]])
    | map(.value |= (to_entries | sort_by(.key) | from_entries)) | from_entries'

# jq definition: a redirect target (an effective URL other than the requested one) without its query string, which
# for CDNs holds short-lived signed credentials (GitHub release assets, S3).
_provenance_unsigned='def unsigned($requested): if . == null or . == $requested then . else sub("[?].*$"; "") end; .'

provenance_canonical() {
    jq --indent 2 "$_provenance_canonical"
}

# Print the server certificate from a peer file (IP, effective URL, then curl's %{certs}) as a JSON object:
# subject, issuer (signer), serial, validity, SHA-256 fingerprint and the issuing certificate's fingerprint.
# Prints nothing when the file holds no certificate.
provenance_tls() {
    local line pem='' fields issuer=''
    local -a certs=()
    while IFS= read -r line; do
        [[ $line != '-----BEGIN CERTIFICATE-----' ]] || pem=
        pem+=$line$'\n'
        [[ $line != '-----END CERTIFICATE-----' ]] || certs+=("$pem")
    done < <(tail -n +3 -- "$1")
    (( ${#certs[@]} )) || return 0
    fields=$(openssl x509 -noout -nameopt RFC2253 -dateopt iso_8601 -subject -issuer -serial -startdate -enddate \
        -fingerprint -sha256 <<< "${certs[0]}") || _installer_fail "Cannot read the TLS certificate in $1."
    if (( ${#certs[@]} > 1 )); then
        issuer=$(openssl x509 -noout -fingerprint -sha256 <<< "${certs[1]}") ||
            _installer_fail "Cannot read the issuing TLS certificate in $1."
    fi
    jq -Rn --arg issuer "$issuer" '
        def hex: sub("^[^=]*="; "") | gsub(":"; "") | ascii_downcase;
        [inputs | capture("^(?<k>[^=]+)=(?<v>.*)$") | {(.k): .v}] | add
        | {subject, issuer, serial: (.serial | ascii_downcase),
           not_before: (.notBefore | sub(" "; "T")), not_after: (.notAfter | sub(" "; "T")),
           sha256: ("=" + ."sha256 Fingerprint" | hex),
           issuer_sha256: (if $issuer == "" then null else $issuer | hex end)}' <<< "$fields"
}

# Response headers worth keeping (`provenance_headers`), as extended regular expressions matched against the whole
# lowercase header name: modification times, validators, sizes and the digests servers and CDNs add (x-checksum-sha1,
# x-amz-checksum-sha256, x-goog-hash, content-md5, digest). Anything else (request IDs, cache and rate-limit
# counters, cookies) changes on every request and would only bloat the records.
provenance_header_patterns=(
    'last-modified' 'etag' 'content-length' 'x-ms-creation-time'
    'content-md5' '(repr-)?digest'
    '.*-(md5|sha1|sha256|sha512)' '.*checksum.*' '.*-hash'
)

# Print the response headers in FILE (`_installer_download`'s .headers) whose names match
# `provenance_header_patterns`, as compact JSON; `null` when FILE is missing, unreadable or keeps no header.
provenance_headers() {
    local headers='' pattern
    pattern=$(IFS='|'; printf '^(%s)$' "${provenance_header_patterns[*]}")
    [[ ! -f $1 ]] || headers=$(jq -c --arg pattern "$pattern" 'if type == "object"
        then with_entries(select(.key | test($pattern))) | if length > 0 then . else null end
        else null end' "$1" 2> /dev/null) || headers=''
    [[ $headers == '{'* && $headers != *$'\n'* ]] || headers=null
    printf '%s\n' "$headers"
}

# Print what a download's PEER_FILE and, for NAME.peer, its NAME.headers say as a JSON object {effective_url, peer_ip,
# tls, headers}: unknown values null, tls and headers left out when not observed; `null` without a peer file.
provenance_peer() {
    local peer_file=$1 ip='' url='' tls='' ip_pattern='^([0-9]{1,3}\.){3}[0-9]{1,3}$|^[0-9a-fA-F:]*:[0-9a-fA-F:.]*$'
    local -a peer=()
    if [[ ! -f $peer_file ]]; then
        echo null
        return
    fi
    mapfile -t -n 2 peer < "$peer_file"
    [[ ! ${peer[0]:-} =~ $ip_pattern ]] || ip=${peer[0]}
    url=${peer[1]:-}
    tls=$(provenance_tls "$peer_file") || return
    jq -cn --arg ip "$ip" --arg url "$url" --argjson tls "${tls:-null}" --argjson headers "$(provenance_headers "${peer_file%.peer}.headers")" '
        def null_if_empty: if . == "" then null else . end;
        {effective_url: ($url | null_if_empty), peer_ip: ($ip | null_if_empty)}
        + (if $tls then {tls: $tls} else {} end) + (if $headers then {headers: $headers} else {} end)'
}

# Record the first successful verification of NAME's KEY from SOURCE_URL (its download's PEER_FILE) without inventing
# history: create the entry, or only fill in what it lacks: peer details and headers observed for the same SOURCE_URL,
# and the archive download; then rewrite the file canonically (unchanged files are not touched). ARCHIVE_URL and
# ARCHIVE_PREFIX (download_verified's capture) give the archive download's details; an empty SOURCE_URL and PEER_FILE
# record only those (`backfill_provenance`). Fill-ins are stamped peer_observed_at, headers_observed_at and
# archive_observed_at. Nothing is written to the local metadata when the checkout's entry lacks nothing observed here.
record_provenance() {
    local name=$1 key=$2 source_url=$3 peer_file=$4 archive_url=${5:-} archive_prefix=${6:-} file checkout
    local timestamp source archive=null staging
    _installer_require jq openssl
    file="$(record_metadata_dir)/provenance/$name.json"
    checkout="$(checkout_metadata_dir)/provenance/$name.json"
    timestamp=$(recorded_timestamp "$name" "$key") || return
    source=$(provenance_peer "$peer_file") || return
    [[ $source != null ]] || source='{}'
    if [[ $archive_prefix ]]; then
        archive=$(provenance_peer "$archive_prefix.peer") || return
        [[ $archive == null ]] ||
            archive=$(jq -c --arg url "$archive_url" "$_provenance_unsigned"' | {url: $url} + (.effective_url |= unsigned($url))' \
                <<< "$archive")
    fi
    if [[ $(readlink -m -- "$file") != "$(readlink -m -- "$checkout")" && -f $checkout ]] &&
            jq -e --arg key "$key" --argjson source "$source" --argjson archive "$archive" '.[$key]
                | ((.peer_ip // "") != "" and (.effective_url // "") != "" or $source.peer_ip == null)
                  and (has("headers") or $source.headers == null) and (has("archive") or $archive == null)' \
                "$checkout" > /dev/null 2>&1; then
        return 0
    fi
    mkdir -p -- "${file%/*}"
    stage_directory staging "${file%/*}"
    if [[ -f $file ]]; then cat -- "$file"; else echo '{}'; fi | jq --indent 2 --arg key "$key" \
        --arg source_url "$source_url" --arg discovered "$timestamp" --arg observed "$_discovery_timestamp" \
        --argjson source "$source" --argjson archive "$archive" "$_provenance_unsigned"'
        | ($source.peer_ip) as $ip | ($source.effective_url | unsigned($source_url)) as $url
        | ($source.headers) as $headers | (if $source.tls then {tls: $source.tls} else {} end) as $tls
        | if has($key) | not then
            .[$key] = {discovered_at: $discovered, checksum_url: (if $source_url == "" then null else $source_url end),
                       effective_url: $url, peer_ip: $ip}
                + $tls + (if $headers then {headers: $headers} else {} end)
                + (if $archive then {archive: $archive} else {} end)
          else .[$key] |= (.discovered_at = $discovered
            | if (.checksum_url // $source_url) == $source_url and $ip and $url
                 and ((.peer_ip // "") == "" or (.effective_url // "") == "")
              then . + {checksum_url: $source_url, peer_ip: $ip, effective_url: $url, peer_observed_at: $observed} + $tls
              else . end
            | if (has("headers") | not) and $headers and (.checksum_url // $source_url) == $source_url
              then . + {headers: $headers, headers_observed_at: $observed} else . end
            | if (has("archive") | not) and $archive
              then . + {archive: $archive, archive_observed_at: $observed} else . end)
          end | '"$_provenance_canonical" > "$staging/provenance.json" || _installer_fail "Cannot update $file."
    cmp -s -- "$staging/provenance.json" "$file" || mv -f -- "$staging/provenance.json" "$file"
}
