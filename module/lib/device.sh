# Device detection and KernelSU/metamodule preflight checks.

DEVICE_MANUFACTURER="unknown"
DEVICE_MODEL="unknown"
DEVICE_ONEUI="unknown"
DEVICE_ONEUI_RAW="unknown"
DEVICE_FINGERPRINT="unknown"
DEVICE_ARCH="unknown"
DEVICE_RELEASE="unknown"
DEVICE_SDK="unknown"
DEVICE_SECURITY_PATCH="unknown"
KSU_VERSION="unknown"
METAMODULE_PATH="unknown"

normalize_oneui() {
    raw=$1
    case "$raw" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$raw" -gt 0 ] 2>/dev/null || return 1
    if [ "$raw" -ge 10000 ]; then
        printf '%s\n' "$((raw / 10000))"
    else
        printf '%s\n' "$raw"
    fi
}

device_detect() {
    if [ "${KSU:-}" != "true" ]; then
        set_error preflight "unsupported device: installer is not running under KernelSU (KSU != true)"
        return 1
    fi

    prop_get() {
        getprop "$1" 2>/dev/null | tr -d '\r' | head -n 1
    }

    DEVICE_MANUFACTURER=$(prop_get ro.product.manufacturer)
    DEVICE_MODEL=$(prop_get ro.product.model)
    DEVICE_ONEUI_RAW=$(prop_get ro.build.version.oneui)
    DEVICE_FINGERPRINT=$(prop_get ro.build.fingerprint)
    DEVICE_RELEASE=$(prop_get ro.build.version.release)
    DEVICE_SDK=$(prop_get ro.build.version.sdk)
    DEVICE_SECURITY_PATCH=$(prop_get ro.build.version.security_patch)
    abi=$(prop_get ro.product.cpu.abi)
    machine=$(uname -m 2>/dev/null || echo unknown)

    manufacturer_lc=$(printf '%s' "$DEVICE_MANUFACTURER" | tr 'A-Z' 'a-z')
    if [ "$manufacturer_lc" != "samsung" ]; then
        set_error preflight "unsupported device: manufacturer '${DEVICE_MANUFACTURER:-unknown}' is not Samsung"
        return 1
    fi

    case "$abi" in
        arm64*) ;;
        *)
            set_error preflight "unsupported architecture: ${ARCH:-unknown} (abi=${abi:-unknown}, machine=${machine:-unknown}); arm64 is required"
            return 1
            ;;
    esac
    if [ "$machine" != "aarch64" ]; then
        set_error preflight "unsupported architecture: ${machine:-unknown}; arm64 is required"
        return 1
    fi
    DEVICE_ARCH=arm64

    if [ -z "$DEVICE_MODEL" ] || [ -z "$DEVICE_FINGERPRINT" ]; then
        set_error preflight "unsupported device: missing Samsung model or build fingerprint"
        return 1
    fi

    if ! DEVICE_ONEUI=$(normalize_oneui "$DEVICE_ONEUI_RAW"); then
        set_error preflight "unsupported device: One UI version not found (ro.build.version.oneui=${DEVICE_ONEUI_RAW:-empty})"
        return 1
    fi

    mm_path=${PROJECTUI_METAMODULE_PATH:-/data/adb/metamodule}
    if [ ! -e "$mm_path" ]; then
        set_error preflight "unsupported device: no active KernelSU metamodule at $mm_path"
        return 1
    fi
    if [ -L "$mm_path" ]; then
        mm_real=$(readlink -f "$mm_path" 2>/dev/null || readlink "$mm_path" 2>/dev/null || true)
    else
        mm_real=$mm_path
    fi
    if [ -z "$mm_real" ] || [ ! -d "$mm_real" ] || [ ! -f "$mm_real/module.prop" ]; then
        set_error preflight "unsupported device: KernelSU metamodule at $mm_path is not active"
        return 1
    fi
    if [ -e "$mm_real/disable" ] || [ -e "$mm_real/remove" ]; then
        set_error preflight "unsupported device: KernelSU metamodule at $mm_path is disabled"
        return 1
    fi
    METAMODULE_PATH="$mm_path -> $mm_real"

    if command -v ksud >/dev/null 2>&1; then
        KSU_VERSION=$(ksud -V 2>/dev/null | head -n 1 | tr -d '\r')
    elif [ -x /data/adb/ksu/bin/ksud ]; then
        KSU_VERSION=$(/data/adb/ksu/bin/ksud -V 2>/dev/null | head -n 1 | tr -d '\r')
    fi
    [ -n "$KSU_VERSION" ] || KSU_VERSION=unknown

    pu_log "device: $DEVICE_MANUFACTURER $DEVICE_MODEL OneUI=$DEVICE_ONEUI ($DEVICE_ONEUI_RAW) arch=$DEVICE_ARCH fp=$DEVICE_FINGERPRINT"
    pu_log "metamodule: $METAMODULE_PATH ksu=$KSU_VERSION"
    return 0
}
