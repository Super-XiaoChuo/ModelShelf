#!/bin/zsh
# Local-only suites: retained source/fixtures, no system Trash, NAS or chmod.
set -euo pipefail
cd "${0:A:h}/.."
LOCAL_TEST_LOG="${MODELSHELF_TEST_LOG:-evidence/resume-v015/tests-safe-$(date +%Y%m%d-%H%M%S).log}"
mkdir -p "${LOCAL_TEST_LOG:h}"
exec /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin \
  TMPDIR=/private/tmp LANG=en_US.UTF-8 MODELSHELF_TEST_LOG="$LOCAL_TEST_LOG" \
  /bin/zsh ./scripts/test.sh \
  --filter 'CapabilityTests|InterruptedMemberRecoveryTests|DeletionStatusTests|RecoveryEntryTests'
