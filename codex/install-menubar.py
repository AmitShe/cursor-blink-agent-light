#!/usr/bin/env python3
"""Build and install Agentfly, with virtual mode and optional USB control."""
import argparse
import datetime
import os
from pathlib import Path
import platform
import plistlib
import shutil
import subprocess
import tempfile
import time


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=Path.home() / 'Applications/Agentfly.app')
    parser.add_argument('--build-only', action='store_true', help='Build the app without installing its login agent')
    parser.add_argument('--universal', action='store_true', help='Build one app for Apple Silicon and Intel')
    args = parser.parse_args()
    source = Path(__file__).resolve().parent / 'menubar'
    destination = args.app.expanduser().resolve()
    label = 'com.amitsheffer.codex-blink-menubar'
    bundle_id = 'com.amitsheffer.agentfly'
    domain = 'gui/' + str(os.getuid())
    agent = Path.home() / 'Library/LaunchAgents' / (label + '.plist')
    with tempfile.TemporaryDirectory(prefix='codex-blink-menu-') as temporary:
        build = Path(temporary)
        app = build / 'Agentfly.app'
        executable = app / 'Contents/MacOS/CodexBlinkMenu'
        executable.parent.mkdir(parents=True)
        resources = app / 'Contents/Resources'
        resources.mkdir(parents=True)
        shutil.copy2(source / 'AppIcon.icns', resources / 'AppIcon.icns')
        architectures = ['arm64', 'x86_64'] if args.universal else [platform.machine()]
        binaries = []
        for architecture in architectures:
            binary = build / ('CodexBlinkMenu-' + architecture)
            subprocess.run([
                '/usr/bin/xcrun', 'swiftc', '-swift-version', '5', '-O',
                '-target', architecture + '-apple-macosx13.0',
                '-module-cache-path', str(build / 'module-cache' / architecture),
                *(str(source / name) for name in ('AppLanguage.swift', 'CodexMonitor.swift', 'LampControl.swift', 'NativeBlinkReader.swift', 'LampUpdates.swift', 'StatusToasts.swift', 'LampPanel.swift', 'ToastPresenter.swift', 'LampApp.swift')),
                '-lsqlite3', '-framework', 'IOKit', '-framework', 'UserNotifications', '-o', str(binary),
            ], check=True)
            binaries.append(binary)
        if len(binaries) == 1:
            shutil.copy2(binaries[0], executable)
        else:
            subprocess.run(['/usr/bin/lipo', '-create', *(str(path) for path in binaries), '-output', str(executable)], check=True)
        info = {
            'CFBundleIdentifier': bundle_id,
            'CFBundleName': 'Agentfly',
            'CFBundleDisplayName': 'Agentfly',
            'CFBundleExecutable': 'CodexBlinkMenu',
            'CFBundleIconFile': 'AppIcon',
            'CFBundlePackageType': 'APPL',
            'CFBundleShortVersionString': '1.3.3',
            'CFBundleVersion': '11',
            'LSMinimumSystemVersion': '13.0',
            'LSUIElement': True,
            'NSHighResolutionCapable': True,
        }
        with (app / 'Contents/Info.plist').open('wb') as file:
            plistlib.dump(info, file)
        subprocess.run(['/usr/bin/codesign', '--force', '--sign', '-', str(app)], check=True)
        if not args.build_only and agent.exists():
            subprocess.run(['/bin/launchctl', 'bootout', domain + '/' + label],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
        destination.parent.mkdir(parents=True, exist_ok=True)
        if destination.exists():
            stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f')
            destination.rename(destination.with_name(destination.name + '.' + stamp + '.bak'))
        shutil.copytree(app, destination)
    print('App:', destination)
    if args.build_only:
        return
    agent.parent.mkdir(parents=True, exist_ok=True)
    (Path.home() / 'Library/Logs/CodexBlink').mkdir(parents=True, exist_ok=True)
    with agent.open('wb') as file:
        plistlib.dump({
            'Label': label,
            'ProgramArguments': [str(destination / 'Contents/MacOS/CodexBlinkMenu')],
            'RunAtLoad': True,
            'ProcessType': 'Interactive',
            'StandardErrorPath': str(Path.home() / 'Library/Logs/CodexBlink/menubar.err.log'),
        }, file)
    # RunAtLoad deliberately has no KeepAlive: closing the UI must stay closed.
    for attempt in range(20):
        result = subprocess.run(['/bin/launchctl', 'bootstrap', domain, str(agent)], capture_output=True, text=True)
        if result.returncode == 0:
            break
        if result.returncode != 5 or attempt == 19:
            raise RuntimeError(result.stderr.strip())
        time.sleep(0.3)
    print('Login agent:', agent)


if __name__ == '__main__':
    main()
