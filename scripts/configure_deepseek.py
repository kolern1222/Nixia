"""Optional interactive setup. Never accept a credential as a CLI argument."""
from pathlib import Path
import getpass
import json
import os
import sys
if not sys.stdin.isatty():
    raise SystemExit("请在交互式终端运行。")
directory = Path.home()/".config"/"nixia"
directory.mkdir(mode=0o700,parents=True,exist_ok=True)
target = directory/"secrets.json"
if target.exists() or target.is_symlink():
    raise SystemExit("配置已存在，未修改。请先自行备份并移走原文件。")
key = getpass.getpass("DeepSeek API Key（输入不回显） ")
if not key or not all(33 <= ord(c) <= 126 for c in key):
    raise SystemExit("输入为空或含无效字符，未写入。")
fd = os.open(target,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
with os.fdopen(fd,"w",encoding="utf-8") as stream:
    json.dump({"dsf_api_key":key},stream)
print("已保存到 ~/.config/nixia/secrets.json，未发起网络请求。")
