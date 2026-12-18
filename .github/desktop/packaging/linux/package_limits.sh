# The limits and the record of the package managers in the checks of the Linux packages, sourced by check_appimage.sh
# and check_package.sh (next to this file); mobile/test/desktop/ci/linux_package_limits_test.dart runs them on fake
# managers. POSIX sh, as the containers of the checks have it.

# bounded LOG LIMIT COMMAND...: runs COMMAND with its output in LOG, stopped after LIMIT seconds. On a failure or a
# stop, the last 40 lines of LOG and the reason, then status 1. Why: in the AppImage check on fedora:44 of Desktop run
# 50204670940 (attempt 2) dnf ran 29 minutes without an end until the limit of the job, and its output went to a file
# of the container that was never printed: nothing told the mirror or the repository it waited for.
bounded() {
  bounded_log=$1
  bounded_limit=$2
  shift 2
  bounded_status=0
  timeout -k 10 "$bounded_limit" "$@" >"$bounded_log" 2>&1 || bounded_status=$?
  [ "$bounded_status" -ne 0 ] || return 0
  tail -n 40 "$bounded_log"
  if [ "$bounded_status" -eq 124 ] || [ "$bounded_status" -eq 137 ]; then
    echo "  $1 stopped after $bounded_limit seconds without an end (its last lines above)"
  else
    echo "  $1 failed (exit $bounded_status)"
  fi
  return 1
}

# stack_versions FAMILY: one line, the versions of the libraries of mpv, PipeWire and Mesa installed here (FAMILY is
# debian, fedora, suse or arch), so that each run has them on record for the day one container fails where another
# passed. The checks run under set -eu: pacman -Q fails when one of them is missing, and grep when none is
# installed, so each query may fail without ending the check
stack_versions() {
  case "$1" in
    debian)
      found=$(dpkg-query -W -f '${db:Status-Abbrev} ${Package}=${Version}\n' 'libmpv*' 'libpipewire-0.3-0*' \
        libgl1-mesa-dri libegl-mesa0 'libgbm1' 'mesa-libgallium' 2>/dev/null | sed -n 's/^ii *//p') || true
      ;;
    fedora | suse)
      found=$(rpm -q mpv-libs libmpv2 pipewire-libs libpipewire-0_3-0 mesa-dri-drivers Mesa-dri mesa-libEGL \
        Mesa-libEGL1 mesa-libgbm libgbm1 2>/dev/null | grep -v 'not installed') || true
      ;;
    arch)
      found=$(pacman -Q mpv libpipewire mesa 2>/dev/null) || true
      ;;
    *) found="" ;;
  esac
  echo "  mpv, PipeWire and Mesa: $(echo "${found:-none of them installed}" | tr '\n' ' ' | sed 's/ *$//')"
}
