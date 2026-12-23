"""Package an immutable tagged release; version comes from the git tag."""
import argparse, json, re
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED
p=argparse.ArgumentParser()
p.add_argument('tag')
p.add_argument('repository')
args=p.parse_args()
if not re.fullmatch(r'v\d+\.\d+\.\d+',args.tag):
    p.error('Only release tags vMAJOR.MINOR.PATCH are accepted.')
if not re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}',args.repository) or args.repository.split('/')[1] in ('.','..'):
    p.error('Repository must be owner/name.')
version=args.tag[1:]
script=Path('proxy-recovery-tray.ps1').read_text(encoding='utf-8-sig')
script,n=re.subn(r"(?m)^\$appVersion\s*=\s*'\d+\.\d+\.\d+'\s*$",lambda _: "$appVersion = '"+version+"'",script)
if n!=1:
    raise SystemExit('Missing or ambiguous application version.')
out=Path('dist');out.mkdir(exist_ok=True)
target=out/('Gemini-Proxy-Fix-'+args.tag+'.zip')
with ZipFile(target,'w',ZIP_DEFLATED) as z:
    z.writestr('proxy-recovery-tray.ps1',script.replace('\n','\r\n').encode('utf-8-sig'))
    z.writestr('version.json',json.dumps({'version':version}))
    z.writestr('update-source.json',json.dumps({'repository':args.repository}))
    for name in ['github-update.ps1','Install.cmd','README.txt','launcher.cs']:
        z.write(name)
    for name in ['icon.svg','icon.ico','icon-ok.svg','icon-ok.ico','icon-warning.svg','icon-warning.ico']:
        z.write(name,'icons/'+name)
with ZipFile(target) as z:
    assert z.testzip() is None
print(target)
