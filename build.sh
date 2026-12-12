#!/bin/sh
# Validate shell scripts and package TetherTun Magisk/KernelSU/APatch module zip
set -e
cd "$(dirname "$0")"

OUT="tether-tun-magisk.zip"

for f in module/common.sh module/hook.sh module/service.sh module/action.sh module/uninstall.sh module/customize.sh; do
  sh -n "$f"
done

chmod +x \
  module/common.sh \
  module/hook.sh \
  module/service.sh \
  module/action.sh \
  module/uninstall.sh \
  module/META-INF/com/google/android/update-binary

rm -f "$OUT"
(
  cd module
  zip -9 -r "../$OUT" . -x '*.DS_Store' '*/.*'
)
echo "已生成: $OUT ($(wc -c < "$OUT" | tr -d ' ') bytes)"
echo "安装: Magisk / KernelSU / APatch → 模块 → 从本地安装 → 选择此 zip"
