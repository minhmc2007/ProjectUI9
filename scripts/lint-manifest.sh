#!/bin/sh
# Validate patch set manifests against the manifest contract.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/toolchain.lock"

lock_val() {
    awk -F= -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$LOCK"
}

CONTRACT=$(lock_val contract)
[ -n "$CONTRACT" ] || { echo "lint: toolchain.lock has no contract" >&2; exit 2; }

status=0
if [ "$#" -gt 0 ]; then
    manifests=$*
else
    manifests=""
    for d in "$ROOT"/module/patches/*; do
        [ -f "$d/manifest.conf" ] || continue
        manifests="$manifests $d/manifest.conf"
    done
    [ -n "$manifests" ] || { echo "lint: no patch set manifests found" >&2; exit 2; }
fi

for manifest in $manifests; do
    if [ ! -f "$manifest" ]; then
        echo "lint: missing manifest: $manifest" >&2
        status=1
        continue
    fi
    patchset_dir=$(dirname -- "$manifest")
    patchset_id=$(basename -- "$patchset_dir")

    if ! awk -v manifest="$manifest" -v patchset_id="$patchset_id" -v contract="$CONTRACT" '
        function fail(msg) {
            print "lint: " manifest ": " msg > "/dev/stderr"
            bad = 1
        }
        function trim(s) {
            sub(/^[ \t\r]+/, "", s)
            sub(/[ \t\r]+$/, "", s)
            return s
        }
        function check_rel_path(p) {
            if (p == "" || p ~ /^\// || p ~ /(^|\/)\.\.(\/|$)/) return 0
            return 1
        }
        function check_abs_path(p) {
            if (p !~ /^\/(system|product|system_ext|vendor)\//) return 0
            if (p ~ /\/$/) return 0
            if (p ~ /(^|\/)\.\.(\/|$)/) return 0
            return 1
        }
        /^[ \t]*$/ || /^[ \t]*#/ { next }
        /^[ \t]*\[/ {
            header = trim($0)
            if (header == "[patchset]") {
                if (section != "") fail("missing blank line? nested section at line " NR)
                if (seen_patchset) fail("duplicate [patchset] section at line " NR)
                seen_patchset = 1
                section = "patchset"; sid = ""
                next
            }
            if (header ~ /^\[profile [a-z0-9][a-z0-9-]*\]$/) {
                sid = header
                sub(/^\[profile /, "", sid); sub(/\]$/, "", sid)
                if (sid in profile_seen) fail("duplicate profile section: " sid)
                profile_seen[sid] = 1
                profile_count++
                profile_ids[profile_count] = sid
                section = "profile"; next
            }
            if (header ~ /^\[target [a-z0-9][a-z0-9-]*\]$/) {
                sid = header
                sub(/^\[target /, "", sid); sub(/\]$/, "", sid)
                if (sid in target_seen) fail("duplicate target section: " sid)
                target_seen[sid] = 1
                target_count++
                target_ids[target_count] = sid
                section = "target"; next
            }
            fail("invalid section header at line " NR ": " header)
            section = "invalid"; sid = ""
            next
        }
        {
            line = $0
            sub(/\r$/, "", line)
            if (line !~ /=/) { fail("expected key=value at line " NR); next }
            eq = index(line, "=")
            key = trim(substr(line, 1, eq - 1))
            val = trim(substr(line, eq + 1))
            k = section ":" sid ":" key
            if (section == "patchset") {
                if (key != "id" && key != "version" && key != "description" && key != "toolchain")
                    fail("unknown [patchset] key: " key)
                if (key in ps) fail("duplicate [patchset] key: " key)
                ps[key] = val
            } else if (section == "profile") {
                if (key != "model" && key != "arch" && key != "oneui" && key != "fingerprint")
                    fail("unknown profile key: " key)
                if (k in seen) fail("duplicate profile key " key " in " sid)
                seen[k] = val
            } else if (section == "target") {
                if (key == "patch") {
                    tn = ++t_patch_count[sid]
                    t_patch[sid SUBSEP tn] = val
                } else if (key == "remove") {
                    rn = ++t_remove_count[sid]
                    t_remove[sid SUBSEP rn] = val
                } else if (key ~ /^sha256\./) {
                    pid = substr(key, 8)
                    if (pid == "") fail("bad sha256 key in target " sid)
                    if (k in seen) fail("duplicate key " key " in target " sid)
                    seen[k] = val
                    t_sha[sid SUBSEP pid] = val
                    t_sha_count[sid]++
                } else if (key ~ /^patched-sha256\./) {
                    pid = substr(key, 16)
                    if (pid == "") fail("bad patched-sha256 key in target " sid)
                    if (k in seen) fail("duplicate key " key " in target " sid)
                    seen[k] = val
                    t_psha[sid SUBSEP pid] = val
                    t_psha_count[sid]++
                } else if (key == "kind" || key == "path" || key == "source" || key == "mode") {
                    if (k in seen) fail("duplicate key " key " in target " sid)
                    seen[k] = val
                } else {
                    fail("unknown target key: " key)
                }
            } else if (section != "invalid") {
                fail("key outside section at line " NR)
            }
            next
        }
        END {
            if (!seen_patchset) fail("missing [patchset] section")
            for (key in ps) {}
            if (ps["id"] == "") fail("[patchset] missing id")
            else if (ps["id"] != patchset_id) fail("patchset id " ps["id"] " does not match directory " patchset_id)
            if (ps["version"] == "") fail("[patchset] missing version")
            if (ps["description"] == "") fail("[patchset] missing description")
            if (ps["toolchain"] == "") fail("[patchset] missing toolchain")
            else if (ps["toolchain"] != contract) fail("toolchain " ps["toolchain"] " does not match toolchain.lock contract " contract)
            if (profile_count == 0) fail("no [profile] sections")
            for (i = 1; i <= profile_count; i++) {
                pid = profile_ids[i]
                if (seen["profile:" pid ":model"] == "") fail("profile " pid " missing model")
                if (seen["profile:" pid ":arch"] == "") fail("profile " pid " missing arch")
                else if (seen["profile:" pid ":arch"] != "arm64") fail("profile " pid " arch must be arm64")
                if (seen["profile:" pid ":oneui"] == "") fail("profile " pid " missing oneui")
                if (seen["profile:" pid ":fingerprint"] == "") fail("profile " pid " missing fingerprint")
            }
            if (target_count == 0) fail("no [target] sections")
            for (i = 1; i <= target_count; i++) {
                tid = target_ids[i]
                kind = seen["target:" tid ":kind"]
                path = seen["target:" tid ":path"]
                if (kind != "xml" && kind != "apk" && kind != "jar" && kind != "file")
                    fail("target " tid " has invalid kind: " kind)
                if (seen["target:" tid ":path"] == "") fail("target " tid " missing path")
                else if (!check_abs_path(path)) fail("target " tid " has invalid path: " path)
                else if (path in target_path_seen) fail("duplicate target path: " path)
                else {
                    for (tpi = 1; tpi <= target_path_count; tpi++) {
                        op = target_path_list[tpi]
                        if (index(path, op "/") == 1 || index(op, path "/") == 1)
                            fail("target " tid " path overlaps " op)
                    }
                    target_path_seen[path] = tid
                    target_path_list[++target_path_count] = path
                }
                if (kind == "file") {
                    src = seen["target:" tid ":source"]
                    if (src == "") fail("file target " tid " missing source")
                    else if (!check_rel_path(src) || src ~ /\.patch$/)
                        fail("file target " tid " has invalid source path: " src)
                    mode = seen["target:" tid ":mode"]
                    if (mode != "" && mode !~ /^[0-7][0-7][0-7]$/ && mode !~ /^0[0-7][0-7][0-7]$/)
                        fail("file target " tid " has invalid mode: " mode)
                    if (t_patch_count[tid] > 0) fail("file target " tid " must not list patch")
                } else {
                    if (("target:" tid ":source") in seen) fail("target " tid " source is only valid for kind=file")
                    if (("target:" tid ":mode") in seen) fail("target " tid " mode is only valid for kind=file")
                    if (t_patch_count[tid] == 0) fail("target " tid " has no patch")
                    for (p = 1; p <= t_patch_count[tid]; p++) {
                        pv = t_patch[tid SUBSEP p]
                        if (!check_rel_path(pv) || pv !~ /\.patch$/) fail("target " tid " has invalid patch path: " pv)
                        else if ((tid SUBSEP pv) in patch_dup) fail("target " tid " lists duplicate patch: " pv)
                        else patch_dup[tid SUBSEP pv] = 1
                        if (kind == "apk" && pv !~ /^[^\/]+\/(res|smali)\/.+\.patch$/)
                            fail("apk target " tid " patch must be under a res/ or smali/ scope directory: " pv)
                    }
                }
                for (r = 1; r <= t_remove_count[tid]; r++) {
                    rv = t_remove[tid SUBSEP r]
                    if (!check_abs_path(rv)) fail("target " tid " has invalid remove path: " rv)
                }
                if (t_sha_count[tid] == 0) fail("target " tid " has no sha256.<profile>")
                for (m = 1; m <= profile_count; m++) {
                    pid = profile_ids[m]
                    hv = t_sha[tid SUBSEP pid]
                    if (hv == "") fail("target " tid " missing sha256." pid)
                    else if (hv !~ /^[0-9a-f]{64}$/) fail("target " tid " has invalid sha256." pid ": " hv)
                }
                if (kind == "xml") {
                    if (t_psha_count[tid] > 0) fail("xml target " tid " must not list patched-sha256.<profile>")
                } else {
                    for (m = 1; m <= profile_count; m++) {
                        pid = profile_ids[m]
                        hv = t_psha[tid SUBSEP pid]
                        if (hv == "") fail("target " tid " missing patched-sha256." pid)
                        else if (hv !~ /^[0-9a-f]{64}$/) fail("target " tid " has invalid patched-sha256." pid ": " hv)
                    }
                }
            }
            # Reject sha256 keys that do not name a declared profile.
            for (key in t_sha) {
                split(key, parts, SUBSEP)
                if (!(parts[2] in profile_seen)) fail("target " parts[1] " references unknown profile " parts[2])
            }
            for (key in t_psha) {
                split(key, parts, SUBSEP)
                if (!(parts[2] in profile_seen)) fail("target " parts[1] " references unknown profile " parts[2])
            }
            if (bad) exit 1
        }
    ' "$manifest"; then
        status=1
    fi

    # Patch references must exist inside the patch set directory and carry safe,
    # in-scope headers.
    awk '
        function flush_target() {
            for (pi = 1; pi <= patch_count; pi++) print target_kind "|" patches[pi]
            patch_count = 0
            target_kind = ""
        }
        /^[ \t]*#/ || /^[ \t]*$/ { next }
        /^[ \t]*\[/ {
            flush_target()
            h = $0
            sub(/\r$/, "", h)
            sub(/^[ \t]+/, "", h)
            sub(/[ \t]+$/, "", h)
            in_target = (h ~ /^\[target /)
            next
        }
        {
            if (!in_target) next
            line = $0
            sub(/\r$/, "", line)
            eq = index(line, "=")
            if (eq == 0) next
            key = substr(line, 1, eq - 1)
            gsub(/[ \t]/, "", key)
            val = substr(line, eq + 1)
            sub(/^[ \t]+/, "", val)
            sub(/[ \t]+$/, "", val)
            if (key == "kind") {
                target_kind = val
            } else if (key == "patch") {
                patches[++patch_count] = val
            }
        }
        END { flush_target() }
    ' "$manifest" | while IFS='|' read -r target_kind rel; do
        case "$rel" in
            /*|../*|*/../*|*/..|..) echo "lint: $manifest: patch path escapes patch set: $rel" >&2; exit 3 ;;
        esac
        case "$rel" in
            *.patch) ;;
            *) echo "lint: $manifest: patch does not end in .patch: $rel" >&2; exit 3 ;;
        esac
        if [ ! -f "$patchset_dir/$rel" ]; then
            echo "lint: $manifest: missing patch file: $rel" >&2
            exit 3
        fi
        scope=""
        if [ "$target_kind" = "apk" ]; then
            scope=${rel#*/}
            scope=${scope%%/*}
        fi
        if ! awk -v scope="$scope" '
            function in_scope(p) {
                if (scope == "res") return p ~ /^res\//
                if (scope == "smali") return p ~ /^smali\// || p ~ /^smali_classes([2-9]|[1-9][0-9]+)\//
                return 1
            }
            function check_path(p, prefix, is_new) {
                if (p == "/dev/null") {
                    if (prefix == "a/") return
                    print "unsupported file deletion header" > "/dev/stderr"
                    bad = 1
                    return
                }
                if (prefix == "a/" && p !~ /^a\//) {
                    print "invalid header path: " p > "/dev/stderr"
                    bad = 1
                    return
                }
                if (prefix == "b/" && p !~ /^b\//) {
                    print "invalid header path: " p > "/dev/stderr"
                    bad = 1
                    return
                }
                if (p ~ /(^|\/)\.\.(\/|$)/) {
                    print "path traversal in header: " p > "/dev/stderr"
                    bad = 1
                    return
                }
                rel = p
                sub(/^[ab]\//, "", rel)
                if (!in_scope(rel)) {
                    print "patch touches path outside " (scope == "" ? "declared" : scope) " scope: " rel > "/dev/stderr"
                    bad = 1
                }
            }
            /^--- / {
                p = $0
                sub(/^--- /, "", p)
                sub(/\r$/, "", p)
                sub(/\t.*$/, "", p)
                check_path(p, "a/", 0)
                next
            }
            /^\+\+\+ / {
                p = $0
                sub(/^\+\+\+ /, "", p)
                sub(/\r$/, "", p)
                sub(/\t.*$/, "", p)
                check_path(p, "b/", 0)
                next
            }
            END { exit bad }
        ' "$patchset_dir/$rel" >&2; then
            echo "lint: $manifest: invalid patch $rel" >&2
            exit 3
        fi
    done || status=1

    awk '
        /^[ \t]*#/ || /^[ \t]*$/ { next }
        /^[ \t]*\[/ {
            h = $0
            sub(/\r$/, "", h)
            sub(/^[ \t]+/, "", h)
            sub(/[ \t]+$/, "", h)
            in_target = (h ~ /^\[target /)
            next
        }
        {
            if (!in_target) next
            line = $0
            sub(/\r$/, "", line)
            eq = index(line, "=")
            if (eq == 0) next
            key = substr(line, 1, eq - 1)
            gsub(/[ \t]/, "", key)
            if (key != "source") next
            val = substr(line, eq + 1)
            sub(/^[ \t]+/, "", val)
            sub(/[ \t]+$/, "", val)
            print val
        }
    ' "$manifest" | while IFS= read -r rel; do
        case "$rel" in
            /*|../*|*/../*|*/..|..) echo "lint: $manifest: source path escapes patch set: $rel" >&2; exit 3 ;;
        esac
        case "$rel" in
            *.patch) echo "lint: $manifest: source must not be a .patch file: $rel" >&2; exit 3 ;;
        esac
        if [ ! -f "$patchset_dir/$rel" ]; then
            echo "lint: $manifest: missing source file: $rel" >&2
            exit 3
        fi
    done || status=1
done

exit "$status"
