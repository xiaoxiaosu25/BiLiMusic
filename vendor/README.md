# 固定 Dart 公共输入

由 `node scripts/tools/export-public.mjs` 显式导出，旧命令 `node scripts/export-public.mjs` 继续可用。升级使用 `--refresh` 并重新运行消费者检查。来源、版本与输入位置见 `manifest.json`，维护源码在 Studio 平台的对应能力 `dart/` 下。

产品编译仅使用本目录中的固定输入，不导入平台、labs 或其他产品内部源码。此处不维护公共修复，数据库、偏好、账号持久化与界面由产品实现。
