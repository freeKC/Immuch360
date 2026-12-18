#!/usr/bin/env python3
"""The packages of Immuch360 Desktop: the Windows installer, the Linux .deb and .rpm, the macOS document types.

The file types the packages offer "Open with" for are listed once, in .github/desktop/file-associations.json: photos
and videos, each extension with a one line description. This script turns that list into what each system reads.

  desktop_installers.py check
      the list is well formed, every extension has its Linux and macOS type below, and mobile/macos/Runner/Info.plist
      declares the list (CFBundleDocumentTypes, UTImportedTypeDeclarations); exit 1 on any finding
  desktop_installers.py macos --write
      sets those two keys of Info.plist from the list
  desktop_installers.py inno --out FILE
      the [Registry] lines of the Windows installer, which packaging/windows/immuch360.iss includes: one ProgID per
      extension (Immuch360.<extension>, named by its description) listed in the OpenWithProgids of the extension, the
      program under Applications\\immuch360.exe with its SupportedTypes, and its Capabilities, which list it in the
      Default apps settings. The default program of an extension (the default value of its key) is never written:
      Windows offers the app in "Open with" and in the settings, and only the user makes it the default.
  desktop_installers.py windows --bundle DIR --label LABEL --file-version A.B.C.D --out DIR [--iscc FILE]
                                [--sign-with DIR]
      those lines, then Inno Setup 6 on the folder that windows_bundle.py made for the ZIP, so that the installer and
      the ZIP carry the same files: <out>/Immuch360-Desktop-<label>-windows-x64-setup.exe. With --sign-with, the tools
      folder of windows_sign.py, Inno Setup signs the uninstaller and the installer through windows_sign.py sign (the
      release workflow, on the folder windows_sign.py bundle signed)
  desktop_installers.py linux --bundle DIR --label LABEL --out DIR [--nfpm FILE] [--patchelf FILE] [--stage-only]
      the bundle of `flutter build linux` under /opt/immuch360 with the launcher /usr/bin/immuch360, the desktop entry
      (its MimeType= made from the list), the icons and the MIME types of the raw camera files, staged in <out>/stage,
      then the .deb and the .rpm made from it by nFPM: <out>/Immuch360-Desktop-<label>-linux-amd64.deb and
      <out>/Immuch360-Desktop-<label>-linux-x86_64.rpm. The bundle loses libdartjni.so (Android only, it needs a Java
      runtime), and patchelf replaces the build folder in the RUNPATH of its libraries by $ORIGIN. When the bundle has
      lib/libsmb2.so (dart_smb2, LGPL-2.1-or-later), its notice and licence go into the copyright file of the .deb
      and into /usr/share/licenses/immuch360/libsmb2/ of the .rpm (mobile/packages/dart_smb2/libsmb2), and the bundle
      must hold its corresponding source, data/flutter_assets/packages/dart_smb2/libsmb2/
      Immuch360-libsmb2-sources.tar.gz, which `mise //mobile:codegen` packs before the build
  desktop_installers.py appimage-tools --out DIR
      appimagetool and the AppImage runtime, with the corresponding source of the runtime, downloaded into DIR and
      checked by the SHA-256 of packaging/linux/appimage/appimage.lock.json (a file already there with the right sum
      is kept)
  desktop_installers.py appimage --bundle DIR --label LABEL --out DIR --tools DIR [--patchelf FILE] [--appdir-only]
                                 [--bundle-libraries [--upgrade-bundled]] [--zsyncmake FILE]
      the same bundle staged as for the packages, laid out as an AppDir (the bundle in immuch360/, the AppRun of
      packaging/linux/appimage that checks the libraries of the system before the start, the desktop entry, the icons,
      the MIME types, the AppStream description, the licences, the notice and the source of the runtime), then made
      into <out>/Immuch360-Desktop-<label>-x86_64.AppImage by appimagetool with the pinned runtime, zstd compressed,
      with its update information (gh-releases-zsync, the release appimage-update of the repository, which
      desktop_release.py keeps on the newest desktop build) and <out>/Immuch360-Desktop-<label>-x86_64.AppImage.zsync
      (zsyncmake), which AppImageUpdate reads. No "linux" in the name: every AppImage is for Linux (the AppImage
      catalogue asks for App-1.0-x86_64.AppImage). With --bundle-libraries (the build on Ubuntu 22.04), WebKitGTK 4.1,
      its JavaScriptCore, libsoup 3 and the libraries of theirs that are not of the system go into usr/lib/fallback,
      each for the systems that lack it (packaging/linux/appimage/bundled-libraries.json, AppRun), with the processes
      of WebKitGTK, their licences and the list of their Debian packages (usr/share/doc/immuch360/bundled), at the
      newest version of the archive (--upgrade-bundled upgrades an older one first, with sudo apt-get). With
      --appdir-only, the AppDir only (<out>/AppDir)
  desktop_installers.py appimage-sources --appdir DIR --label LABEL --out DIR
      the corresponding source of the bundled libraries whose licence asks for it (the LGPL ones), as Ubuntu publishes
      it (the .dsc and the files it lists, from the pool of the Ubuntu archive, each checked by the SHA-256 the
      .dsc gives), in one archive:
      <out>/Immuch360-Desktop-<label>-appimage-sources.tar, an asset of each desktop release
  desktop_installers.py versions --label LABEL
      the version of the Linux packages for a label of desktop_version.py

LABEL is the label of desktop_version.py: 3.3.0-rc.0-desktop.5 on a desktop pre-release tag, 3.3.0-rc.0-23 on a
fork release tag, 3.3.0-rc.0-23-d7103a7 otherwise. --associations and --plist point at other files (the tests use
fixtures). Only the Python standard library is used, as on every runner.
"""
from __future__ import annotations

import argparse
import datetime
import hashlib
import json
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import urllib.error
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
HERE = pathlib.Path(__file__).resolve().parent
ASSOCIATIONS = HERE / 'file-associations.json'
PLIST = ROOT / 'mobile' / 'macos' / 'Runner' / 'Info.plist'
ISS = HERE / 'packaging' / 'windows' / 'immuch360.iss'
LINUX_TEMPLATES = HERE / 'packaging' / 'linux'
ICONS = ROOT / 'mobile' / 'macos' / 'Runner' / 'Assets.xcassets' / 'AppIcon.appiconset'

APP_NAME = 'Immuch360 Desktop'
# The name of the sign tool given to Inno Setup (/S<name>=<command>), which immuch360.iss uses when SignToolName is set
SIGN_TOOL = 'immuch360sign'
APP_ID = 'com.aprogsys.immuch360'
EXE = 'immuch360.exe'
PROG_ID = 'Immuch360.{}'
CAPABILITIES = r'Software\Immuch360\Immuch360 Desktop\Capabilities'
DESCRIPTION = 'Photos and videos, 360° included, from Immich, your folders and your network shares'
# The one line of the Linux packages (under 80 characters for Debian)
SUMMARY = 'Photos and videos, 360° included, with or without an Immich server'
HOMEPAGE = 'https://github.com/freeKC/Immuch360'

EXTENSION = re.compile(r'^[0-9a-z]{1,10}$')
# Strict on purpose: the label ends up in file names, package versions and the command line of the compilers
LABEL = re.compile(r'^(\d+\.\d+\.\d+)(?:-([0-9A-Za-z.]+))?-(\d{1,5}|desktop\.\d{1,5})(?:-([0-9a-z]{4,40}))?$')
FILE_VERSION = re.compile(r'^\d+\.\d+\.\d+\.\d+$')
# The text rules of the repository: a dash is never punctuation
DASH = re.compile(' \x2d |[\u2013\u2014]')

# What Linux calls the types of the list: the types of shared-mime-info (freedesktop.org.xml), and for the raw files of
# 360° cameras, which it does not know, types this package declares (/usr/share/mime/packages/<app id>.xml), each a
# kind of the container it is: extension to (type, parent type)
LINUX_MIME = {
    'jpg': ['image/jpeg'],
    'jpeg': ['image/jpeg'],
    'png': ['image/png'],
    'heic': ['image/heif', 'image/heic'],
    'heif': ['image/heif', 'image/heic'],
    'avif': ['image/avif'],
    'webp': ['image/webp'],
    'tif': ['image/tiff'],
    'tiff': ['image/tiff'],
    'dng': ['image/x-adobe-dng'],
    'mp4': ['video/mp4'],
    'mov': ['video/quicktime'],
    'm4v': ['video/mp4', 'video/x-m4v'],
    'mkv': ['video/x-matroska'],
    'webm': ['video/webm'],
}
LINUX_OWN_MIME = {
    'insp': ('image/x-insta360-insp', 'image/jpeg'),
    'insv': ('video/x-insta360-insv', 'video/mp4'),
    '360': ('video/x-gopro-360', 'video/mp4'),
    'osv': ('video/x-dji-osv', 'video/mp4'),
    # The AV2 streams of the reference encoder (store/m2/av2-2026-11-02/plan-2026-11-02.md, section 1.1): an IVF file
    # (the name FFmpeg gives the type) and a Section 5 stream of OBUs, neither a kind of another container
    'ivf': ('video/x-ivf', 'application/octet-stream'),
    'obu': ('video/x-av2-obu', 'application/octet-stream'),
}
# What macOS calls them: the uniform type identifiers of the system, and those the app imports (declares for itself,
# without owning them): the raw camera files, and three types older macOS versions may not declare (the system's own
# declaration wins where there is one)
MACOS_UTI = {
    'jpg': 'public.jpeg',
    'jpeg': 'public.jpeg',
    'png': 'public.png',
    'heic': 'public.heic',
    'heif': 'public.heif',
    'webp': 'org.webmproject.webp',
    'tif': 'public.tiff',
    'tiff': 'public.tiff',
    'dng': 'com.adobe.raw-image',
    'mp4': 'public.mpeg-4',
    'mov': 'com.apple.quicktime-movie',
    'm4v': 'com.apple.m4v-video',
}
MACOS_IMPORTED = {
    'avif': ('public.avif', ['public.image']),
    'mkv': ('org.matroska.mkv', ['public.movie']),
    'webm': ('org.webmproject.webm', ['public.movie']),
    'insp': ('com.aprogsys.immuch360.insp', ['public.jpeg']),
    'insv': ('com.aprogsys.immuch360.insv', ['public.mpeg-4']),
    '360': ('com.aprogsys.immuch360.gopro-360', ['public.mpeg-4']),
    'osv': ('com.aprogsys.immuch360.osv', ['public.mpeg-4']),
    'ivf': ('com.aprogsys.immuch360.ivf', ['public.movie']),
    'obu': ('com.aprogsys.immuch360.av2-obu', ['public.movie']),
}

# The libraries the Linux bundle needs from the system. Its ELF files link GTK 3 and GLib (the Flutter engine and every
# plugin), libsecret (flutter_secure_storage_linux), WebKitGTK 4.1 with libsoup 3 (desktop_webview_window, the window
# of a server's OAuth sign in), libepoxy (the engine), and glibc 2.34 and libstdc++ of GCC 11 at least (the build runs
# on Ubuntu 22.04); libmpv is not linked but opened by media_kit and media_kit_video when the app starts (libmpv.so,
# .so.2 or .so.1, whichever the distribution has: the videos play with it, IMMUCH360-NOTE.md of media_kit_video in
# github.com/immuch360/media_kit_360, patch 8). Debian and Ubuntu renamed some libraries for 64 bit time (libgtk-3-0t64 on Ubuntu 24.04 and Debian 13):
# either name satisfies the package. libsmb2.so, which dart_smb2 would download built on glibc 2.38, is built on Ubuntu
# 22.04 by the workflow (.github/desktop/libsmb2/build_linux.sh), so the SMB shares open on every system the packages
# accept. xdg-user-dirs answers path_provider's documents folder (xdg-user-dir DOCUMENTS), which background_downloader
# asks at start: a Fedora without it (its containers, a minimal install) stops on the splash page. Checked by packaging/linux/check_package.sh in containers: every library each ELF file of /opt/immuch360 needs
# is found once the package is installed, and the installed app plays a video.
DEB_DEPENDS = [
    'libc6 (>= 2.34)',
    'libstdc++6 (>= 11)',
    'libgtk-3-0t64 | libgtk-3-0',
    'libglib2.0-0t64 | libglib2.0-0',
    'libsecret-1-0',
    'libwebkit2gtk-4.1-0',
    'libsoup-3.0-0',
    'libepoxy0',
    'libmpv2 | libmpv1',
    'xdg-user-dirs',
]
RPM_DEPENDS = [
    'glibc >= 2.34',
    'libstdc++',
    'gtk3',
    'glib2',
    'libsecret',
    'webkit2gtk4.1',
    'libsoup3',
    'libepoxy',
    'mpv-libs',
    'xdg-user-dirs',
]
# Built by the jni package whenever a JDK is found, for Android only: it needs the libjvm.so of a Java runtime, as
# dartjni.dll does on Windows (windows_bundle.py leaves that one out too)
LINUX_LEFT_OUT = ('libdartjni.so',)
# libsmb2 (LGPL-2.1-or-later), the library of the SMB shares that dart_smb2 bundles as lib/libsmb2.so: its notice and
# licence texts, also shown on the licence page of the app (mobile/packages/dart_smb2/IMMUCH360-NOTE.md)
LIBSMB2_NOTICES = ROOT / 'mobile' / 'packages' / 'dart_smb2' / 'libsmb2'
LIBSMB2_TEXTS = ('NOTICE', 'COPYING', 'LICENCE-LGPL-2.1.txt')
LIBSMB2_LICENSES = 'usr/share/licenses/immuch360/libsmb2'
# Its corresponding source, an asset of the app that the code generation packs and NOTICE names
LIBSMB2_SOURCES = 'data/flutter_assets/packages/dart_smb2/libsmb2/Immuch360-libsmb2-sources.tar.gz'
ICON_SIZES = (16, 32, 64, 128, 256, 512)
# The AppImage (issue 22, release 52): its templates, and the tools and runtime sources pinned by their SHA-256
APPIMAGE_TEMPLATES = LINUX_TEMPLATES / 'appimage'
APPIMAGE_LOCK = APPIMAGE_TEMPLATES / 'appimage.lock.json'
APPIMAGE_RUNTIME_DOC = 'usr/share/doc/immuch360/appimage-runtime'
# The libraries the AppImage brings for the systems that lack them (AppRun), and where their notices and list go
APPIMAGE_BUNDLED = APPIMAGE_TEMPLATES / 'bundled-libraries.json'
APPIMAGE_BUNDLED_DOC = 'usr/share/doc/immuch360/bundled'
APPIMAGE_FALLBACK = 'usr/lib/fallback'
# What AppImageUpdate reads in the AppImage: the .zsync of the release appimage-update of the repository, which
# desktop_release.py replaces with that of each new desktop build. Not "latest": the Latest release of the repository
# is the one of the phones, which has no AppImage
APPIMAGE_UPDATE_TAG = 'appimage-update'
APPIMAGE_UPDATE_INFORMATION = f'gh-releases-zsync|freeKC|Immuch360|{APPIMAGE_UPDATE_TAG}|Immuch360-Desktop-*-x86_64.AppImage.zsync'
# The glibc the AppImage says it needs when objdump cannot read the bundle: that of Ubuntu 22.04, where it is built
APPIMAGE_GLIBC = '2.35'


class Problem(Exception):
    pass


def load(path: pathlib.Path = ASSOCIATIONS) -> dict:
    """The list as {extension: (kind, description)}, kind 'photo' or 'video', in the order of the file."""
    data = json.loads(path.read_text(encoding='utf-8'))
    if not isinstance(data, dict) or set(data) != {'photos', 'videos'}:
        raise Problem(f'{path.name}: two maps, "photos" and "videos", extension to description')
    types = {}
    for key, kind in (('photos', 'photo'), ('videos', 'video')):
        if not isinstance(data[key], dict) or not data[key]:
            raise Problem(f'{path.name}: "{key}" is not a map of extensions')
        for extension, description in data[key].items():
            if not EXTENSION.match(extension):
                raise Problem(f'{path.name}: {extension!r} is not an extension in lower case, without its dot')
            if extension in types:
                raise Problem(f'{path.name}: {extension} is listed twice')
            if not isinstance(description, str) or not description.strip() or '\n' in description:
                raise Problem(f'{path.name}: {extension} needs a one line description')
            types[extension] = (kind, description)
    return types


def findings(types: dict) -> list:
    """What the list lacks for the packages, beyond its form (load() checks that)."""
    found = []
    for extension, (_, description) in types.items():
        if DASH.search(description):
            found.append(f'{extension}: a dash used as punctuation in "{description}"')
        if extension not in LINUX_MIME and extension not in LINUX_OWN_MIME:
            found.append(f'{extension}: no Linux MIME type in desktop_installers.py (LINUX_MIME or LINUX_OWN_MIME)')
        if extension not in MACOS_UTI and extension not in MACOS_IMPORTED:
            found.append(f'{extension}: no macOS type in desktop_installers.py (MACOS_UTI or MACOS_IMPORTED)')
    return found


def parse_label(label: str) -> dict:
    match = LABEL.match(label)
    if not match:
        raise Problem(f'label {label!r} is not one of desktop_version.py (3.3.0-rc.0-desktop.5, 3.3.0-rc.0-23, '
                      '3.3.0-rc.0-23-d7103a7)')
    version, prerelease, build, commit = match.groups()
    return {'version': version, 'prerelease': prerelease or '', 'build': build, 'commit': commit or ''}


def linux_version(label: str) -> dict:
    """The version of the .deb and the .rpm: 3.3.0~rc.0-desktop.5, 3.3.0~rc.0-23, 3.3.0~rc.0-23.d7103a7.

    The pre-release part follows a tilde, which both systems sort before the release itself (3.3.0~rc.0 comes before
    3.3.0), and what follows the version is the package release: the desktop build, the fork build, or the fork build
    and the commit of a build between two releases.
    """
    parts = parse_label(label)
    release = parts['build'] + (f".{parts['commit']}" if parts['commit'] else '')
    upstream = parts['version'] + (f"~{parts['prerelease']}" if parts['prerelease'] else '')
    return {
        'version': parts['version'],
        'prerelease': parts['prerelease'],
        'release': release,
        'deb': f'{upstream}-{release}',
        'rpm': f'{upstream}-{release}',
    }


# --- macOS -------------------------------------------------------------------------------------------------------


def macos_declarations(types: dict) -> tuple:
    """CFBundleDocumentTypes (one per type identifier, ranked Alternate: offered, never the default) and
    UTImportedTypeDeclarations."""
    documents, imported, seen = [], {}, set()
    for extension, (kind, description) in types.items():
        if extension in MACOS_IMPORTED:
            identifier, conforms = MACOS_IMPORTED[extension]
            declaration = imported.setdefault(identifier, {
                'UTTypeConformsTo': conforms,
                'UTTypeDescription': description,
                'UTTypeIdentifier': identifier,
                'UTTypeTagSpecification': {'public.filename-extension': []},
            })
            declaration['UTTypeTagSpecification']['public.filename-extension'].append(extension)
            if extension in LINUX_OWN_MIME:
                declaration['UTTypeTagSpecification']['public.mime-type'] = [LINUX_OWN_MIME[extension][0]]
        else:
            identifier = MACOS_UTI[extension]
        if identifier in seen:
            continue
        seen.add(identifier)
        documents.append({
            'CFBundleTypeName': description,
            'CFBundleTypeRole': 'Viewer',
            'LSHandlerRank': 'Alternate',
            'LSItemContentTypes': [identifier],
        })
    return documents, list(imported.values())


def macos_findings(types: dict, plist_path: pathlib.Path) -> list:
    plist = plistlib.loads(plist_path.read_bytes())
    documents, imported = macos_declarations(types)
    found = []
    if plist.get('CFBundleDocumentTypes') != documents:
        found.append(f'{plist_path.name}: CFBundleDocumentTypes differs from {ASSOCIATIONS.name}')
    if plist.get('UTImportedTypeDeclarations') != imported:
        found.append(f'{plist_path.name}: UTImportedTypeDeclarations differs from {ASSOCIATIONS.name}')
    if found:
        found.append('run: python3 .github/desktop/desktop_installers.py macos --write')
    return found


def macos_write(types: dict, plist_path: pathlib.Path) -> None:
    plist = plistlib.loads(plist_path.read_bytes())
    plist['CFBundleDocumentTypes'], plist['UTImportedTypeDeclarations'] = macos_declarations(types)
    plist_path.write_bytes(plistlib.dumps(plist))


# --- Windows -----------------------------------------------------------------------------------------------------


def inno_string(text: str) -> str:
    """A quoted parameter of an Inno Setup entry: quotes doubled, a brace that is not a constant doubled."""
    return '"' + text.replace('"', '""') + '"'


def inno_text(text: str) -> str:
    """Free text (a description) in an Inno Setup parameter, braces kept as they are."""
    return inno_string(text.replace('{', '{{'))


def inno_registry(types: dict) -> str:
    command = '"{app}\\' + EXE + '" "%1"'
    icon = '"{app}\\' + EXE + '",0'
    lines = [
        '; Made by .github/desktop/desktop_installers.py from .github/desktop/file-associations.json: do not edit.',
        '; HKA is HKLM for an installation for all users, HKCU for one user. No entry writes the default value of an',
        '; extension key, which names its default program: the app is offered in "Open with" and in the Default',
        '; apps settings, never made the default.',
        '',
        '; The program, as "Open with" and its "Choose another app" list show it',
        f'Root: HKA; Subkey: "Software\\Classes\\Applications\\{EXE}"; ValueType: string; ValueName: "FriendlyAppName"; '
        f'ValueData: {inno_text(APP_NAME)}; Flags: uninsdeletekey',
        f'Root: HKA; Subkey: "Software\\Classes\\Applications\\{EXE}\\DefaultIcon"; ValueType: string; '
        f'ValueData: {inno_string(icon)}',
        f'Root: HKA; Subkey: "Software\\Classes\\Applications\\{EXE}\\shell\\open\\command"; ValueType: string; '
        f'ValueData: {inno_string(command)}',
        '',
        '; Its Capabilities, which list it in Settings, Apps, Default apps',
        'Root: HKA; Subkey: "Software\\Immuch360"; Flags: uninsdeletekeyifempty',
        'Root: HKA; Subkey: "Software\\Immuch360\\Immuch360 Desktop"; Flags: uninsdeletekey',
        f'Root: HKA; Subkey: "{CAPABILITIES}"; ValueType: string; ValueName: "ApplicationName"; '
        f'ValueData: {inno_text(APP_NAME)}',
        f'Root: HKA; Subkey: "{CAPABILITIES}"; ValueType: string; ValueName: "ApplicationDescription"; '
        f'ValueData: {inno_text(DESCRIPTION)}',
        f'Root: HKA; Subkey: "{CAPABILITIES}"; ValueType: string; ValueName: "ApplicationIcon"; '
        f'ValueData: {inno_string(icon)}',
        f'Root: HKA; Subkey: "Software\\RegisteredApplications"; ValueType: string; ValueName: {inno_text(APP_NAME)}; '
        f'ValueData: "{CAPABILITIES}"; Flags: uninsdeletevalue',
    ]
    for extension, (kind, description) in types.items():
        prog_id = PROG_ID.format(extension)
        classes = 'Software\\Classes'
        lines += [
            '',
            f'; .{extension}, a {kind}: {description}',
            f'Root: HKA; Subkey: "{classes}\\{prog_id}"; ValueType: string; ValueData: {inno_text(description)}; '
            'Flags: uninsdeletekey',
            f'Root: HKA; Subkey: "{classes}\\{prog_id}\\DefaultIcon"; ValueType: string; ValueData: {inno_string(icon)}',
            f'Root: HKA; Subkey: "{classes}\\{prog_id}\\shell\\open\\command"; ValueType: string; '
            f'ValueData: {inno_string(command)}',
            f'Root: HKA; Subkey: "{classes}\\.{extension}"; Flags: uninsdeletekeyifempty',
            f'Root: HKA; Subkey: "{classes}\\.{extension}\\OpenWithProgids"; Flags: uninsdeletekeyifempty',
            f'Root: HKA; Subkey: "{classes}\\.{extension}\\OpenWithProgids"; ValueType: string; ValueName: "{prog_id}"; '
            'ValueData: ""; Flags: uninsdeletevalue',
            f'Root: HKA; Subkey: "{classes}\\Applications\\{EXE}\\SupportedTypes"; ValueType: string; '
            f'ValueName: ".{extension}"; ValueData: ""',
            f'Root: HKA; Subkey: "{CAPABILITIES}\\FileAssociations"; ValueType: string; ValueName: ".{extension}"; '
            f'ValueData: "{prog_id}"',
        ]
    return '\n'.join(lines) + '\n'


def write_inno(types: dict, out: pathlib.Path) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    # With its byte order mark, Inno Setup reads the file as UTF-8 (the descriptions have a degree sign)
    out.write_text(inno_registry(types), encoding='utf-8-sig', newline='\r\n')


def find_iscc() -> str | None:
    found = shutil.which('iscc') or shutil.which('ISCC.exe')
    if found:
        return found
    for variable in ('ProgramFiles(x86)', 'ProgramFiles'):
        candidate = pathlib.Path(os.environ.get(variable, ''), 'Inno Setup 6', 'ISCC.exe')
        if os.environ.get(variable) and candidate.is_file():
            return str(candidate)
    return None


def inno_version() -> str | None:
    """The version of Inno Setup 6 Windows records for its installation, or None (not Windows, not found)."""
    try:
        import winreg
    except ImportError:
        return None
    for hive, key in ((winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'),
                      (winreg.HKEY_LOCAL_MACHINE, r'SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'),
                      (winreg.HKEY_CURRENT_USER, r'Software\Microsoft\Windows\CurrentVersion\Uninstall')):
        try:
            with winreg.OpenKey(hive, key + r'\Inno Setup 6_is1') as handle:
                return str(winreg.QueryValueEx(handle, 'DisplayVersion')[0])
        except OSError:
            continue
    return None


def sha256(path: pathlib.Path) -> str:
    digest = hashlib.sha256()
    with open(path, 'rb') as stream:
        for block in iter(lambda: stream.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def windows(args, types: dict) -> int:
    parse_label(args.label)
    if not FILE_VERSION.match(args.file_version):
        raise Problem(f'--file-version {args.file_version!r} is not A.B.C.D')
    if not (args.bundle / EXE).is_file():
        raise Problem(f'{args.bundle} has no {EXE}: give the folder windows_bundle.py made')
    iscc = args.iscc or find_iscc()
    if not iscc:
        raise Problem('Inno Setup 6 not found: install it (https://jrsoftware.org/isinfo.php) or give --iscc')
    version = inno_version()
    if version is not None:
        print(f'Inno Setup {version}')
        if not version.startswith('6.'):
            raise Problem(f'Inno Setup {version}: packaging/windows/immuch360.iss is written for Inno Setup 6')
    args.out.mkdir(parents=True, exist_ok=True)
    associations = args.out / 'immuch360-associations.iss'
    write_inno(types, associations)
    name = f'Immuch360-Desktop-{args.label}-windows-x64-setup'
    command = [iscc, '/Qp', f'/DSourceDir={args.bundle.resolve()}', f'/DAppLabel={args.label}',
               f'/DFileVersion={args.file_version}', f'/DAssociations={associations.resolve()}',
               f'/O{args.out.resolve()}', f'/F{name}']
    if args.sign_with:
        if not (args.sign_with / 'signing.json').is_file():
            raise Problem(f'{args.sign_with} has no signing.json: run windows_sign.py tools --dir {args.sign_with}')
        # Inno Setup runs the command for each file it signs, $f standing for the quoted file and $q for a quote
        script = HERE / 'windows_sign.py'
        command += [f'/S{SIGN_TOOL}=$q{sys.executable}$q $q{script}$q sign --tools $q{args.sign_with.resolve()}$q $f',
                    f'/DSignToolName={SIGN_TOOL}']
    command.append(str(ISS))
    print(' '.join(command))
    if args.dry_run:
        return 0
    result = subprocess.run(command)
    associations.unlink()
    setup = args.out / f'{name}.exe'
    if result.returncode != 0 or not setup.is_file():
        print(f'Inno Setup failed (exit {result.returncode})')
        return 1
    print(f'installer: {setup} ({setup.stat().st_size / 1e6:.1f} MB), SHA-256 {sha256(setup)}')
    return 0


# --- Linux -------------------------------------------------------------------------------------------------------


def desktop_entry(types: dict) -> str:
    mime = []
    for extension in types:
        for name in LINUX_MIME.get(extension) or [LINUX_OWN_MIME[extension][0]]:
            if name not in mime:
                mime.append(name)
    template = (LINUX_TEMPLATES / 'immuch360.desktop.in').read_text(encoding='utf-8')
    return template.replace('@MIME_TYPES@', ';'.join(mime) + ';')


def mime_package(types: dict) -> str:
    entries = []
    for extension, (kind, description) in types.items():
        if extension not in LINUX_OWN_MIME:
            continue
        name, parent = LINUX_OWN_MIME[extension]
        entries.append(
            f'  <mime-type type="{name}">\n'
            f'    <comment>{description}</comment>\n'
            f'    <sub-class-of type="{parent}"/>\n'
            f'    <generic-icon name="{"image" if kind == "photo" else "video"}-x-generic"/>\n'
            f'    <glob pattern="*.{extension}"/>\n'
            '  </mime-type>\n')
    return ('<?xml version="1.0" encoding="UTF-8"?>\n'
            '<!-- The raw files of 360° cameras and the AV2 streams, which shared-mime-info does not know, so that the\n'
            '     file managers offer Immuch360 Desktop for them; made by .github/desktop/desktop_installers.py -->\n'
            '<mime-info xmlns="http://www.freedesktop.org/standards/shared-mime-info">\n'
            + ''.join(entries) + '</mime-info>\n')


def run_paths(lib: pathlib.Path, patchelf: str | None) -> None:
    """The plugins of a Flutter Linux build keep the folder they were built in as their RUNPATH (the ephemeral folder
    of the build machine): an installed package must not search a folder of the CI, so it becomes $ORIGIN, the lib
    folder itself, where the engine library they link is. The libraries load the same: the executable loads them and
    the engine from $ORIGIN/lib first."""
    for path in sorted(lib.glob('*.so*')):
        if not path.is_file() or path.read_bytes()[:4] != b'\x7fELF':
            continue
        if not patchelf:
            raise Problem('patchelf not found: install it (apt install patchelf) or give --patchelf')
        current = subprocess.run([patchelf, '--print-rpath', str(path)], capture_output=True, text=True, check=True)
        found = current.stdout.strip()
        if found and any(not part.startswith('$ORIGIN') for part in found.split(':')):
            subprocess.run([patchelf, '--set-rpath', '$ORIGIN', str(path)], check=True)
            print(f'RUNPATH of lib/{path.name}: {found} is now $ORIGIN')


def nfpm_config(stage: pathlib.Path, label: str) -> dict:
    version = linux_version(label)

    def file(relative, mode=0o644, packager=None, kind=None):
        entry = {'src': str(stage / relative), 'dst': '/' + relative, 'file_info': {'mode': mode}}
        if packager:
            entry['packager'] = packager
        if kind:
            entry['type'] = kind
        return entry

    contents = [{'src': str(stage / 'opt' / 'immuch360'), 'dst': '/opt/immuch360', 'type': 'tree'}]
    contents.append(file('usr/bin/immuch360', 0o755))
    contents.append(file(f'usr/share/applications/{APP_ID}.desktop'))
    contents.append(file(f'usr/share/mime/packages/{APP_ID}.xml'))
    contents += [file(f'usr/share/icons/hicolor/{size}x{size}/apps/{APP_ID}.png') for size in ICON_SIZES]
    contents.append(file('usr/share/doc/immuch360/copyright', packager='deb'))
    contents.append(file('usr/share/licenses/immuch360/LICENSE', packager='rpm', kind='license'))
    if (stage / LIBSMB2_LICENSES).is_dir():
        contents += [file(f'{LIBSMB2_LICENSES}/{name}', packager='rpm', kind='license') for name in LIBSMB2_TEXTS]
    return {
        'name': 'immuch360',
        'arch': 'amd64',
        'platform': 'linux',
        'version': version['version'],
        'version_schema': 'none',
        'prerelease': version['prerelease'],
        'release': version['release'],
        'section': 'graphics',
        'priority': 'optional',
        'maintainer': 'FreeKC <7538438+freeKC@users.noreply.github.com>',
        'description': f'{SUMMARY}\n'
                       'Immuch360 Desktop is the computer version of Immuch360, a media app for 360° photos and\n'
                       'videos and for flat ones: the timeline and albums of your Immich server, the folders of the\n'
                       'computer, SMB, WebDAV and DLNA shares and Plex servers, in one window.',
        'vendor': 'Immuch360',
        'homepage': HOMEPAGE,
        'license': 'AGPL-3.0-only',
        'contents': contents,
        'overrides': {'deb': {'depends': DEB_DEPENDS}, 'rpm': {'depends': RPM_DEPENDS}},
        'rpm': {'group': 'Applications/Multimedia', 'summary': SUMMARY},
    }


def stage_linux(args, types: dict) -> pathlib.Path:
    bundle = args.bundle
    if not (bundle / 'immuch360').is_file() or not (bundle / 'data').is_dir() or not (bundle / 'lib').is_dir():
        raise Problem(f'{bundle} is not the bundle of flutter build linux (immuch360, data/, lib/)')
    stage = args.out / 'stage'
    if stage.exists():
        shutil.rmtree(stage)
    app = stage / 'opt' / 'immuch360'
    shutil.copytree(bundle, app, symlinks=True)
    for name in LINUX_LEFT_OUT:
        if (app / 'lib' / name).is_file():
            (app / 'lib' / name).unlink()
            print(f'left out: lib/{name}')
    run_paths(app / 'lib', args.patchelf or shutil.which('patchelf'))

    def write(relative, text, mode=0o644):
        path = stage / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8', newline='\n')
        path.chmod(mode)

    launcher = (LINUX_TEMPLATES / 'immuch360.sh.in').read_text(encoding='utf-8').replace('@LABEL@', args.label)
    write('usr/bin/immuch360', launcher, 0o755)
    write(f'usr/share/applications/{APP_ID}.desktop', desktop_entry(types))
    write(f'usr/share/mime/packages/{APP_ID}.xml', mime_package(types))
    licence = (ROOT / 'LICENSE').read_text(encoding='utf-8')
    copyright_text = (f'{APP_NAME}, {HOMEPAGE}\nA fork of Immich, https://github.com/immich-app/immich\n'
                      'Copyright: the Immuch360 and Immich contributors\nLicense: AGPL-3.0-only\n\n' + licence)
    if (app / 'lib' / 'libsmb2.so').is_file():
        missing = [name for name in LIBSMB2_TEXTS if not (LIBSMB2_NOTICES / name).is_file()]
        if missing:
            raise Problem(f'the notice and licence of libsmb2 must travel with lib/libsmb2.so, not found in '
                          f'{LIBSMB2_NOTICES}: {", ".join(missing)}')
        if not (app / LIBSMB2_SOURCES).is_file():
            raise Problem(f'the corresponding source of libsmb2 must travel with lib/libsmb2.so, not in the bundle: '
                          f'{LIBSMB2_SOURCES} (mise //mobile:codegen packs it before flutter build linux)')
        texts = {name: (LIBSMB2_NOTICES / name).read_text(encoding='utf-8') for name in LIBSMB2_TEXTS}
        copyright_text += ('\n' + '-' * 78 + '\n\n/opt/immuch360/lib/libsmb2.so, the library of the SMB shares\n'
                           'License: LGPL-2.1-or-later\n\n' + texts['NOTICE'] + '\n' + texts['LICENCE-LGPL-2.1.txt'])
        for name, text in texts.items():
            write(f'{LIBSMB2_LICENSES}/{name}', text)
        print('notice and licence of libsmb2 added to the copyright file and the licences of the .rpm')
    write('usr/share/doc/immuch360/copyright', copyright_text)
    write('usr/share/licenses/immuch360/LICENSE', licence)
    for size in ICON_SIZES:
        target = stage / 'usr' / 'share' / 'icons' / 'hicolor' / f'{size}x{size}' / 'apps' / f'{APP_ID}.png'
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ICONS / f'app_icon_{size}.png', target)
        target.chmod(0o644)
    config = args.out / 'nfpm.json'
    config.write_text(json.dumps(nfpm_config(stage, args.label), indent=2, ensure_ascii=False) + '\n',
                      encoding='utf-8')
    return config


def linux(args, types: dict) -> int:
    version = linux_version(args.label)
    args.out.mkdir(parents=True, exist_ok=True)
    config = stage_linux(args, types)
    print(f'staged in {args.out / "stage"}, nFPM configuration {config}; package version {version["deb"]}')
    if args.stage_only:
        return 0
    nfpm = args.nfpm or shutil.which('nfpm')
    if not nfpm:
        raise Problem('nFPM not found: give --nfpm (https://nfpm.goreleaser.com)')
    made = []
    for packager, arch in (('deb', 'amd64'), ('rpm', 'x86_64')):
        target = args.out / f'Immuch360-Desktop-{args.label}-linux-{arch}.{packager}'
        result = subprocess.run([nfpm, 'package', '--config', str(config), '--packager', packager,
                                 '--target', str(target)])
        if result.returncode != 0 or not target.is_file():
            print(f'nFPM failed for the {packager} (exit {result.returncode})')
            return 1
        made.append(target)
    for target in made:
        print(f'{target.name}: {target.stat().st_size / 1e6:.1f} MB, SHA-256 {sha256(target)}')
    return 0


# --- the AppImage ------------------------------------------------------------------------------------------------


def appimage_lock(path: pathlib.Path = APPIMAGE_LOCK) -> dict:
    """The pins of appimage.lock.json: appimagetool, the runtime, the sources of the runtime"""
    lock = json.loads(path.read_text(encoding='utf-8'))
    entries = [lock.get('appimagetool'), lock.get('runtime'), *(lock.get('sources') or [])]
    for entry in entries:
        if not isinstance(entry, dict) or not all(isinstance(entry.get(key), str) for key in ('url', 'sha256', 'file')):
            raise Problem(f'{path.name}: every entry needs its url, sha256 and file')
        if not re.fullmatch(r'[0-9a-f]{64}', entry['sha256']) or not entry['url'].startswith('https://'):
            raise Problem(f'{path.name}: {entry["file"]} needs an https address and a SHA-256 of 64 hex digits')
        if '/' in entry['file']:
            raise Problem(f'{path.name}: {entry["file"]} is a file name, not a path')
    if len(lock.get('sources') or []) < 1:
        raise Problem(f'{path.name}: the corresponding source of the runtime must be listed')
    return lock


def appimage_tools(args) -> int:
    """Downloads what the lock pins into args.out, each file checked by its SHA-256"""
    lock = appimage_lock(args.lock)
    args.out.mkdir(parents=True, exist_ok=True)
    for entry in [lock['appimagetool'], lock['runtime'], *lock['sources']]:
        target = args.out / entry['file']
        if target.is_file() and sha256(target) == entry['sha256']:
            print(f'{entry["file"]}: already there')
            continue
        partial = target.with_name(target.name + '.partial')
        for attempt in range(1, 4):
            try:
                request = urllib.request.Request(entry['url'], headers={'User-Agent': 'immuch360-desktop-installers'})
                with urllib.request.urlopen(request, timeout=300) as response, open(partial, 'wb') as stream:
                    shutil.copyfileobj(response, stream, 1 << 20)
                break
            except OSError as error:
                print(f'{entry["file"]}: attempt {attempt} of 3 failed ({error})')
                if attempt == 3:
                    raise
        found = sha256(partial)
        if found != entry['sha256']:
            partial.unlink()
            raise Problem(f'{entry["file"]}: SHA-256 {found}, the lock pins {entry["sha256"]}')
        partial.replace(target)
        print(f'{entry["file"]}: {target.stat().st_size} bytes, SHA-256 checked')
    for entry in (lock['appimagetool'], lock['runtime']):
        (args.out / entry['file']).chmod(0o755)
    return 0


def glibc_needed(app: pathlib.Path) -> str:
    """The newest glibc version the ELF files of [app] ask for (GLIBC_2.34 in objdump -T), APPIMAGE_GLIBC when objdump
    is not there"""
    objdump = shutil.which('objdump')
    if not objdump:
        return APPIMAGE_GLIBC
    newest = (0, 0)
    for path in [app / 'immuch360', *sorted((app / 'lib').glob('*.so*'))]:
        if not path.is_file() or path.read_bytes()[:4] != b'\x7fELF':
            continue
        result = subprocess.run([objdump, '-T', str(path)], capture_output=True, text=True)
        for major, minor in re.findall(r'\bGLIBC_(\d+)\.(\d+)\b', result.stdout):
            newest = max(newest, (int(major), int(minor)))
    return f'{newest[0]}.{newest[1]}' if newest != (0, 0) else APPIMAGE_GLIBC


def appimage_desktop_entry(text: str, label: str) -> str:
    """The desktop entry of the packages for the AppImage: no TryExec (the tools that integrate an AppImage rewrite
    Exec, and a TryExec they leave would hide the entry), and the version of the AppImage"""
    lines = [line for line in text.splitlines() if not line.startswith('TryExec=')]
    return '\n'.join(lines) + f'\nX-AppImage-Version={label}\n'


def appimage_name(label: str) -> str:
    return f'Immuch360-Desktop-{label}-x86_64.AppImage'


def bundled_config(path: pathlib.Path = APPIMAGE_BUNDLED) -> dict:
    config = json.loads(path.read_text(encoding='utf-8'))
    for key in ('required', 'host', 'licences', 'webkit'):
        if key not in config:
            raise Problem(f'{path.name}: no {key}')
    for name, entry in config['licences'].items():
        if not isinstance(entry.get('licence'), str) or not isinstance(entry.get('source'), bool):
            raise Problem(f'{path.name}: {name} needs its licence and whether its source travels')
        terms = re.split(r'\s+(?:AND|OR)\s+', entry['licence'])
        if ' OR ' not in entry['licence'] and any(term.startswith('GPL-') for term in terms):
            raise Problem(f'{path.name}: {name} is under the GPL only, which the AppImage does not bundle')
    return config


def is_host(name: str, config: dict) -> bool:
    import fnmatch
    return any(fnmatch.fnmatchcase(name, pattern) for pattern in config['host'])


def elf_needed(path: pathlib.Path) -> list:
    result = subprocess.run(['objdump', '-p', str(path)], capture_output=True, text=True, check=True)
    return re.findall(r'^\s*NEEDED\s+(\S+)', result.stdout, re.MULTILINE)


def resolved_paths(paths: list, library_path: str) -> dict:
    """The path of every library the files link, as the loader of the build system finds it (ldd)"""
    found = {}
    env = dict(os.environ, LD_LIBRARY_PATH=library_path)
    for path in paths:
        result = subprocess.run(['ldd', str(path)], capture_output=True, text=True, env=env)
        for name, target in re.findall(r'^\s*(\S+) => (/\S+) \(0x', result.stdout, re.MULTILINE):
            found.setdefault(name, target)
        missing = re.findall(r'^\s*(\S+) => not found', result.stdout, re.MULTILINE)
        if missing:
            raise Problem(f'{path.name}: the build system lacks {", ".join(sorted(set(missing)))}')
    return found


def debian_package(path: str) -> dict:
    """The Debian package of a file of the build system, with its version and its source package"""
    real = os.path.realpath(path)
    candidates = [path, real]
    for candidate in list(candidates):
        if candidate.startswith('/usr/lib/'):
            candidates.append(candidate[len('/usr'):])
        elif candidate.startswith('/lib/'):
            candidates.append('/usr' + candidate)
    for candidate in candidates:
        result = subprocess.run(['dpkg', '-S', candidate], capture_output=True, text=True)
        if result.returncode == 0:
            package = result.stdout.split(':', 1)[0].strip()
            break
    else:
        raise Problem(f'{path}: no Debian package holds it')
    query = subprocess.run(['dpkg-query', '-W', '-f=${Version}\t${source:Package}\t${source:Version}', package],
                           capture_output=True, text=True, check=True).stdout.split('\t')
    return {'package': package, 'version': query[0], 'source': query[1], 'source_version': query[2]}


def outdated_packages(packages: list) -> list:
    """The packages whose installed version is older than the one apt would install (a runner image of some days)"""
    result = subprocess.run(['apt-cache', 'policy', *packages], capture_output=True, text=True, check=True,
                            env=dict(os.environ, LC_ALL='C'))
    outdated = []
    for block in re.split(r'^(?=\S)', result.stdout, flags=re.MULTILINE):
        name = re.match(r'^(\S+):', block)
        installed = re.search(r'^\s+Installed: (\S+)', block, re.MULTILINE)
        candidate = re.search(r'^\s+Candidate: (\S+)', block, re.MULTILINE)
        if name and installed and candidate and installed.group(1) != candidate.group(1):
            outdated.append(f'{name.group(1)} {installed.group(1)} -> {candidate.group(1)}')
    return outdated


def bundle_libraries(appdir: pathlib.Path, config: dict, upgrade: bool = False) -> list:
    """WebKitGTK 4.1, its JavaScriptCore, libsoup 3 and the libraries of theirs that are not of the system, each in a
    folder of its own under usr/lib/fallback, with the processes of WebKitGTK, their licences and their list. The
    libraries go in at the newest version of the archive (the corresponding source of an older one may be gone from
    it): with upgrade, the outdated packages are brought up to it first (sudo apt-get), otherwise the build stops"""
    app = appdir / 'immuch360'
    inside = {path.name for path in (app / 'lib').iterdir()}
    webkit = config['webkit']
    webkit_folder = pathlib.Path(webkit['folder'])
    helpers = sorted(path for path in webkit_folder.rglob('*') if path.is_file() and not path.is_symlink()
                     and path.read_bytes()[:4] == b'\x7fELF' and path.name != 'MiniBrowser')
    if not helpers:
        raise Problem(f'no processes of WebKitGTK in {webkit_folder}: install libwebkit2gtk-4.1-0 on the build system')
    roots = [app / 'immuch360', *sorted(path for path in (app / 'lib').glob('*.so*') if path.is_file()), *helpers]
    paths = resolved_paths(roots, str(app / 'lib'))
    bundled = {}
    queue = []
    for root in roots:
        queue += elf_needed(root)
    while queue:
        name = queue.pop(0)
        if name in bundled or name in inside or is_host(name, config):
            continue
        if name not in paths:
            # A library a bundled library needs that the files above do not link themselves
            paths.update(resolved_paths([pathlib.Path(bundled_path) for bundled_path in
                                         (entry['path'] for entry in bundled.values())], str(app / 'lib')))
            if name not in paths:
                raise Problem(f'{name}: the loader of the build system does not find it')
        bundled[name] = {'name': name, 'path': paths[name], **debian_package(paths[name])}
        queue += elf_needed(pathlib.Path(paths[name]))
    missing = [name for name in config['required'] if name not in bundled]
    if missing:
        raise Problem(f'not followed from the bundle: {", ".join(missing)} (the host list of '
                      f'{APPIMAGE_BUNDLED.name} holds it, or no plugin links it any more)')
    unknown = sorted({entry['source'] for entry in bundled.values() if entry['source'] not in config['licences']})
    if unknown:
        listing = '\n'.join(f'  {entry["name"]}: {entry["package"]} {entry["version"]} (source {entry["source"]})'
                            for entry in bundled.values())
        raise Problem(f'source packages without a licence in {APPIMAGE_BUNDLED.name}: {", ".join(unknown)}; '
                      f'the libraries to bundle:\n{listing}')
    outdated = outdated_packages(sorted({entry['package'] for entry in bundled.values()}))
    if outdated:
        if not upgrade:
            raise Problem('packages older than the archive\'s, whose libraries would be bundled: ' + ', '.join(outdated))
        print('brought up to the version of the archive before they are bundled: ' + ', '.join(outdated))
        subprocess.run(['sudo', '-n', 'apt-get', 'install', '-y', '-q', '--only-upgrade',
                        *(line.split()[0] for line in outdated)], check=True,
                       env=dict(os.environ, DEBIAN_FRONTEND='noninteractive'))
        return bundle_libraries(appdir, config, upgrade=False)

    fallback = appdir / APPIMAGE_FALLBACK
    for name, entry in bundled.items():
        target = fallback / name / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(entry['path'], target)
        target.chmod(0o755)
    # The processes of WebKitGTK at the path the library of the AppImage reads, relative to the folder usr
    library = fallback / webkit['library'] / webkit['library']
    data = library.read_bytes()
    old, new = webkit['folder'].encode(), webkit['relative'].encode()
    if len(old) != len(new):
        raise Problem(f'{webkit["relative"]} must be as long as {webkit["folder"]}')
    count = data.count(old)
    if count == 0:
        raise Problem(f'{webkit["library"]} does not name {webkit["folder"]}: the processes would not be found')
    library.write_bytes(data.replace(old, new))
    for helper in helpers:
        target = appdir / 'usr' / helper.relative_to('/usr')
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(helper, target)
        target.chmod(0o755)
    print(f'{webkit["library"]}: {count} mentions of {webkit["folder"]} made relative to usr/ of the AppImage; '
          f'{len(helpers)} files of WebKitGTK: {", ".join(str(h.relative_to(webkit_folder)) for h in helpers)}')

    # The licence of each Debian package, and the list, which appimage-sources reads
    doc = appdir / APPIMAGE_BUNDLED_DOC
    packages = {}
    for entry in bundled.values():
        packages.setdefault(entry['package'], entry)
    for package in sorted(packages):
        copyright_file = pathlib.Path('/usr/share/doc') / package / 'copyright'
        if not copyright_file.is_file():
            raise Problem(f'{package}: no {copyright_file}')
        target = doc / package / 'copyright'
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(copyright_file, target)
        target.chmod(0o644)
    rows = []
    for name in sorted(bundled):
        entry = bundled[name]
        licence = config['licences'][entry['source']]
        rows.append({'library': name, 'package': entry['package'], 'version': entry['version'],
                     'source': entry['source'], 'source_version': entry['source_version'],
                     'licence': licence['licence'], 'source_with_release': licence['source'],
                     'bytes': (fallback / name / name).stat().st_size})
    (doc / 'libraries.json').write_text(json.dumps(rows, indent=2) + '\n', encoding='utf-8')
    width = max(len(row['library']) for row in rows)
    lines = [
        'The libraries the Immuch360 Desktop AppImage brings for the systems that lack them',
        '',
        'Each one is used only where the system does not have it (AppRun, at the top of the AppImage). They are the',
        'libraries of Ubuntu 22.04 (jammy, with its updates) that WebKitGTK 4.1, its JavaScriptCore and libsoup 3 need,',
        'with the files of WebKitGTK in usr/lib/x86_64-linux-gnu/webkit2gtk-4.1; their library was changed in one',
        f'place only: the folder of those files, {webkit["folder"]}, is read as {webkit["relative"]}, relative to the',
        'folder usr of the AppImage. The copyright file of each Debian package is in the folder of its name next to this',
        'file. The corresponding source of the libraries under the LGPL (source: yes below), as Ubuntu publishes it,',
        'is the asset Immuch360-Desktop-<label>-appimage-sources.tar of the release of this AppImage on',
        f'{HOMEPAGE}/releases, and Ubuntu keeps it at https://launchpad.net/ubuntu/+source/<source>.',
        '',
        f'{"library".ljust(width)}  package (version), source package, licence, source',
    ]
    for row in rows:
        lines.append(f'{row["library"].ljust(width)}  {row["package"]} ({row["version"]}), {row["source"]}, '
                     f'{row["licence"]}, {"yes" if row["source_with_release"] else "no"}')
    (doc / 'LIBRARIES.txt').write_text('\n'.join(lines) + '\n', encoding='utf-8')
    total = sum(row['bytes'] for row in rows) + sum(helper.stat().st_size for helper in helpers)
    print(f'bundled for the systems that lack them: {len(rows)} libraries, {total / 1e6:.1f} MB before compression')
    for row in rows:
        print(f'  {row["library"]}: {row["package"]} {row["version"]}, {row["licence"]}')
    return rows


# The pools of the Ubuntu archive, the first one tried first (IMMUCH360_UBUNTU_POOLS, separated by spaces, for the
# tests). A pool that fails or is slow costs one attempt of [UBUNTU_TIMEOUT] at most, and the next pool is tried at
# once: with 300 s per attempt and three attempts on the first pool, a slow mirror took the 15 minutes of the step
# (Desktop run 50204670940, mirrors.edge.kernel.org: "Network is unreachable", "Connection reset by peer")
UBUNTU_POOLS = tuple(os.environ.get('IMMUCH360_UBUNTU_POOLS', '').split()) or (
    'https://mirrors.edge.kernel.org/ubuntu/pool', 'http://archive.ubuntu.com/ubuntu/pool')

# How long one attempt waits for its connection, and then for each read of its answer (IMMUCH360_UBUNTU_TIMEOUT, in
# seconds, for the tests): the largest source archive comes in a minute on a good day, never with 20 s of silence
UBUNTU_TIMEOUT = float(os.environ.get('IMMUCH360_UBUNTU_TIMEOUT') or 20)

# Rounds over the pools before a file counts as not downloaded
UBUNTU_ROUNDS = 3

# The pools that failed an attempt in this run, tried after the others for the next files
_failed_pools: set = set()


def _download(url: str) -> bytes:
    """One attempt at [url], with the time limit of one attempt"""
    request = urllib.request.Request(url, headers={'User-Agent': 'immuch360-desktop-installers'})
    with urllib.request.urlopen(request, timeout=UBUNTU_TIMEOUT) as response:
        return response.read()


def _download_from(bases: tuple, path: str) -> bytes:
    """[path] from the first of [bases] that gives it, in [UBUNTU_ROUNDS] rounds over them: a base that fails or is
    slow is left at once for the next one, and comes last for the next files. A base that says 404 is not asked again
    for [path]; a 404 of every base is a file they do not have (HTTPError 404). When some said 404 and the others
    failed in every round, the file may be on the ones that failed: Problem, as when all of them failed"""
    missing = set()
    for attempt in range(1, UBUNTU_ROUNDS + 1):
        for base in sorted(bases, key=lambda base: base in _failed_pools):
            if base in missing:
                continue
            url = f'{base}/{path}'
            try:
                data = _download(url)
                _failed_pools.discard(base)
                return data
            except urllib.error.HTTPError as error:
                if error.code == 404:
                    missing.add(base)
                    continue
                _failed_pools.add(base)
                print(f'{url}: round {attempt} of {UBUNTU_ROUNDS} failed ({error})')
            except (OSError, TimeoutError) as error:
                _failed_pools.add(base)
                print(f'{url}: round {attempt} of {UBUNTU_ROUNDS} failed ({error})')
        if len(missing) == len(bases):
            raise urllib.error.HTTPError(f'{bases[0]}/{path}', 404, 'Not Found', None, None)
    raise Problem(f'{path}: not downloaded from {", ".join(bases)}')


def ubuntu_source(source: str, version: str, folder: pathlib.Path) -> list:
    """The .dsc of a source package of Ubuntu at a version and the files it lists, from the pool of the archive (main or
    universe), each file checked by the SHA-256 of the .dsc; the names of the files"""
    prefix = source[:4] if source.startswith('lib') else source[0]
    bare = version.split(':', 1)[-1]
    dsc_name = f'{source}_{bare}.dsc'

    def save(dsc: bytes, bases: tuple, under: str) -> list:
        text = dsc.decode('utf-8', 'replace')
        listed = re.search(r'^Checksums-Sha256:\n((?: .+\n)+)', text, re.MULTILINE)
        if not listed:
            raise Problem(f'{dsc_name}: no Checksums-Sha256')
        (folder / dsc_name).write_bytes(dsc)
        names = [dsc_name]
        for digest, _, name in (line.split() for line in listed.group(1).splitlines()):
            # From any pool: the SHA-256 of the .dsc checks it
            data = _download_from(bases, f'{under}/{name}' if under else name)
            if hashlib.sha256(data).hexdigest() != digest:
                raise Problem(f'{name}: not the SHA-256 its .dsc gives')
            (folder / name).write_bytes(data)
            names.append(name)
        return names

    # A pool that failed may have had the .dsc where the others said 404: the next component and Launchpad are asked
    # all the same (a package of universe asked under main, the first pool 404 and the second one down: Desktop run
    # 50274409885, libsoup3), and the failure is told only when none of them gave it
    failed = None
    for component in ('main', 'universe'):
        under = f'{component}/{prefix}/{source}'
        try:
            dsc = _download_from(UBUNTU_POOLS, f'{under}/{dsc_name}')
        except urllib.error.HTTPError:
            continue
        except Problem as error:
            failed = error
            continue
        return save(dsc, UBUNTU_POOLS, under)
    # Launchpad keeps the files of every version it published, a superseded one too
    for name_version in dict.fromkeys((version, bare)):
        base = f'https://launchpad.net/ubuntu/+archive/primary/+sourcefiles/{source}/{name_version}'
        try:
            dsc = _download_from((base,), dsc_name)
        except urllib.error.HTTPError:
            continue
        except Problem as error:
            failed = error
            continue
        return save(dsc, (base,), '')
    if failed:
        raise failed
    raise Problem(f'{dsc_name}: in no pool of the Ubuntu archive (main, universe) and not on Launchpad')


def appimage_sources(args) -> int:
    """The corresponding source of the bundled libraries whose licence asks for it, in one tar archive"""
    rows = json.loads((args.appdir / APPIMAGE_BUNDLED_DOC / 'libraries.json').read_text(encoding='utf-8'))
    wanted = sorted({(row['source'], row['source_version']) for row in rows if row['source_with_release']})
    work = args.out / 'appimage-sources'
    if work.exists():
        shutil.rmtree(work)
    work.mkdir(parents=True)
    for source, version in wanted:
        folder = work / f'{source}_{version}'
        folder.mkdir()
        files = ubuntu_source(source, version, folder)
        print(f'{source} {version}: {", ".join(files)}')
    (work / 'README.txt').write_text(
        'The corresponding source of the libraries under the LGPL that the Immuch360 Desktop AppImage brings\n\n'
        'Each folder is a source package of Ubuntu 22.04 as the archive of Ubuntu publishes it (the .dsc, the\n'
        'original archive and the Debian changes); `dpkg-source -x <name>.dsc` unpacks it, and its debian/rules\n'
        'builds the libraries. The AppImage lists every library it brings, with its package and licence, in\n'
        f'{APPIMAGE_BUNDLED_DOC}/LIBRARIES.txt.\n', encoding='utf-8')
    target = args.out / f'Immuch360-Desktop-{args.label}-appimage-sources.tar'
    if target.exists():
        target.unlink()
    # No compression: the archives inside are compressed already
    subprocess.run(['tar', '--sort=name', '--owner=0', '--group=0', '--numeric-owner', '--mtime=@0', '-cf',
                    str(target), '-C', str(work), '.'], check=True)
    print(f'{target.name}: {target.stat().st_size / 1e6:.1f} MB, {len(wanted)} source packages, SHA-256 {sha256(target)}')
    return 0


def stage_appimage(args, types: dict) -> pathlib.Path:
    """The AppDir of the AppImage, in <out>/AppDir, from the folder the packages are staged from"""
    lock = appimage_lock(args.lock)
    stage_linux(args, types)
    stage = args.out / 'stage'
    appdir = args.out / 'AppDir'
    if appdir.exists():
        shutil.rmtree(appdir)
    shutil.copytree(stage / 'opt' / 'immuch360', appdir / 'immuch360', symlinks=True)
    shutil.copytree(stage / 'usr' / 'share', appdir / 'usr' / 'share', symlinks=True)

    def write(relative, text, mode=0o644):
        path = appdir / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8', newline='\n')
        path.chmod(mode)

    glibc = glibc_needed(appdir / 'immuch360')
    apprun = (APPIMAGE_TEMPLATES / 'AppRun.in').read_text(encoding='utf-8')
    write('AppRun', apprun.replace('@LABEL@', args.label).replace('@GLIBC@', glibc), 0o755)
    write('fallback/xdg-user-dir', (APPIMAGE_TEMPLATES / 'xdg-user-dir').read_text(encoding='utf-8'), 0o755)
    entry = appimage_desktop_entry((stage / 'usr' / 'share' / 'applications' / f'{APP_ID}.desktop')
                                   .read_text(encoding='utf-8'), args.label)
    write(f'{APP_ID}.desktop', entry)
    write(f'usr/share/applications/{APP_ID}.desktop', entry)
    shutil.copyfile(ICONS / 'app_icon_256.png', appdir / f'{APP_ID}.png')
    (appdir / '.DirIcon').symlink_to(f'{APP_ID}.png')
    epoch = int(os.environ.get('SOURCE_DATE_EPOCH') or 0) or None
    day = (datetime.datetime.fromtimestamp(epoch, datetime.timezone.utc) if epoch
           else datetime.datetime.now(datetime.timezone.utc)).strftime('%Y-%m-%d')
    metainfo = (APPIMAGE_TEMPLATES / f'{APP_ID}.metainfo.xml.in').read_text(encoding='utf-8')
    # Under the name the AppImage tools look for (the lint of the AppImage catalogue reads *.appdata.xml only), which
    # AppStream reads as well as .metainfo.xml
    write(f'usr/share/metainfo/{APP_ID}.appdata.xml',
          metainfo.replace('@VERSION@', linux_version(args.label)['version']).replace('@DATE@', day))
    # The notice and the corresponding source of the runtime, which statically links libfuse (LGPL-2.1-or-later)
    doc = appdir / APPIMAGE_RUNTIME_DOC
    doc.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(APPIMAGE_TEMPLATES / 'RUNTIME-NOTICE.txt', doc / 'RUNTIME-NOTICE.txt')
    shutil.copyfile(LIBSMB2_NOTICES / 'LICENCE-LGPL-2.1.txt', doc / 'LICENCE-LGPL-2.1.txt')
    for entry in lock['sources']:
        source = args.tools / entry['file']
        if not source.is_file() or sha256(source) != entry['sha256']:
            raise Problem(f'{source} is not the file the lock pins: run appimage-tools --out {args.tools} first')
        shutil.copyfile(source, doc / entry['file'])
    for path in doc.iterdir():
        path.chmod(0o644)
    if getattr(args, 'bundle_libraries', False):
        bundle_libraries(appdir, bundled_config(args.bundled), upgrade=args.upgrade_bundled)
    print(f'AppDir in {appdir}: the bundle in immuch360/, AppRun asking glibc {glibc} or later')
    return appdir


def appimage(args, types: dict) -> int:
    parse_label(args.label)
    args.out.mkdir(parents=True, exist_ok=True)
    appdir = stage_appimage(args, types)
    if args.appdir_only:
        return 0
    lock = appimage_lock(args.lock)
    tool = args.tools / lock['appimagetool']['file']
    runtime = args.tools / lock['runtime']['file']
    for entry, path in ((lock['appimagetool'], tool), (lock['runtime'], runtime)):
        if not path.is_file() or sha256(path) != entry['sha256']:
            raise Problem(f'{path} is not the file the lock pins: run appimage-tools --out {args.tools} first')
    target = args.out / appimage_name(args.label)
    zsync = target.with_name(target.name + '.zsync')
    for old in (target, zsync):
        if old.exists():
            old.unlink()
    # appimagetool is an AppImage itself: extracted and run, without FUSE. The update information points at the
    # release appimage-update, not at the Latest release of the repository, which is the one of the phones
    env = dict(os.environ, APPIMAGE_EXTRACT_AND_RUN='1', ARCH='x86_64')
    result = subprocess.run([str(tool), '--no-appstream', '--comp', 'zstd', '--runtime-file', str(runtime),
                             '--updateinformation', APPIMAGE_UPDATE_INFORMATION, str(appdir), str(target)], env=env)
    if result.returncode != 0 or not target.is_file():
        print(f'appimagetool failed (exit {result.returncode})')
        return 1
    target.chmod(0o755)
    head = target.read_bytes()[:12]
    if head[:4] != b'\x7fELF' or head[8:11] != b'AI\x02':
        raise Problem(f'{target.name} does not start with the ELF header and the AI 2 mark of a type 2 AppImage')
    # The .zsync of the final file, its URL the name of the AppImage next to it (desktop_release.py writes the full
    # address into the copy of the release appimage-update); made here when appimagetool did not
    def zsync_header() -> str:
        return zsync.read_bytes().split(b'\n\n', 1)[0].decode('ascii', 'replace') if zsync.is_file() else ''

    if f'\nURL: {target.name}\n' not in f'\n{zsync_header()}\n':
        zsyncmake = args.zsyncmake or shutil.which('zsyncmake')
        if not zsyncmake:
            raise Problem('no zsyncmake (the zsync package) for the .zsync of the AppImage')
        if zsync.exists():
            zsync.unlink()
        subprocess.run([zsyncmake, '-u', target.name, '-o', str(zsync), str(target)], check=True, cwd=args.out)
    header = zsync_header()
    if f'\nURL: {target.name}\n' not in f'\n{header}\n':
        raise Problem(f'{zsync.name}: its URL is not {target.name}:\n{header}')
    print(f'{target.name}: {target.stat().st_size / 1e6:.1f} MB, SHA-256 {sha256(target)}')
    print(f'{zsync.name}: {zsync.stat().st_size / 1e3:.0f} kB, update information {APPIMAGE_UPDATE_INFORMATION}')
    return 0


# --- command line ------------------------------------------------------------------------------------------------


def main(argv=None) -> int:
    # The lines of this script stay in order with those of the programs it runs (Inno Setup, nFPM, patchelf)
    sys.stdout.reconfigure(line_buffering=True)
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument('--associations', type=pathlib.Path, default=ASSOCIATIONS)
    commands = parser.add_subparsers(dest='command', required=True)
    check = commands.add_parser('check', help='the list, its types and Info.plist')
    check.add_argument('--plist', type=pathlib.Path, default=PLIST)
    macos = commands.add_parser('macos', help='write the document types of Info.plist')
    macos.add_argument('--plist', type=pathlib.Path, default=PLIST)
    macos.add_argument('--write', action='store_true', required=True)
    inno = commands.add_parser('inno', help='the [Registry] lines of the Windows installer')
    inno.add_argument('--out', type=pathlib.Path, required=True)
    win = commands.add_parser('windows', help='the Windows installer')
    win.add_argument('--bundle', type=pathlib.Path, required=True, help='the folder windows_bundle.py made')
    win.add_argument('--label', required=True)
    win.add_argument('--file-version', required=True)
    win.add_argument('--out', type=pathlib.Path, required=True)
    win.add_argument('--iscc', help='ISCC.exe of Inno Setup 6')
    win.add_argument('--sign-with', type=pathlib.Path, help='the tools folder of windows_sign.py: sign the installer')
    win.add_argument('--dry-run', action='store_true', help='print the compiler command only')
    lin = commands.add_parser('linux', help='the .deb and the .rpm')
    lin.add_argument('--bundle', type=pathlib.Path, required=True, help='build/linux/x64/release/bundle')
    lin.add_argument('--label', required=True)
    lin.add_argument('--out', type=pathlib.Path, required=True)
    lin.add_argument('--nfpm', help='the nfpm program')
    lin.add_argument('--patchelf', help='the patchelf program, for the RUNPATH of the libraries')
    lin.add_argument('--stage-only', action='store_true', help='stage and write the nFPM configuration only')
    tools = commands.add_parser('appimage-tools', help='appimagetool, the runtime and its source, checked')
    tools.add_argument('--out', type=pathlib.Path, required=True)
    tools.add_argument('--lock', type=pathlib.Path, default=APPIMAGE_LOCK)
    image = commands.add_parser('appimage', help='the AppImage')
    image.add_argument('--bundle', type=pathlib.Path, required=True, help='build/linux/x64/release/bundle')
    image.add_argument('--label', required=True)
    image.add_argument('--out', type=pathlib.Path, required=True)
    image.add_argument('--tools', type=pathlib.Path, required=True, help='the folder of appimage-tools')
    image.add_argument('--lock', type=pathlib.Path, default=APPIMAGE_LOCK)
    image.add_argument('--patchelf', help='the patchelf program, for the RUNPATH of the libraries')
    image.add_argument('--appdir-only', action='store_true', help='lay out the AppDir only')
    image.add_argument('--bundle-libraries', action='store_true',
                       help='bring WebKitGTK, libsoup 3 and their libraries for the systems that lack them')
    image.add_argument('--bundled', type=pathlib.Path, default=APPIMAGE_BUNDLED, help=argparse.SUPPRESS)
    image.add_argument('--upgrade-bundled', action='store_true',
                       help='with --bundle-libraries: upgrade the outdated packages of the bundled libraries first')
    image.add_argument('--zsyncmake', help='the zsyncmake program, for the .zsync of the AppImage')
    sources = commands.add_parser('appimage-sources', help='the source of the bundled LGPL libraries, in one archive')
    sources.add_argument('--appdir', type=pathlib.Path, required=True, help='the AppDir of appimage --appdir-only')
    sources.add_argument('--label', required=True)
    sources.add_argument('--out', type=pathlib.Path, required=True)
    versions = commands.add_parser('versions', help='the version of the Linux packages')
    versions.add_argument('--label', required=True)
    args = parser.parse_args(argv)

    try:
        if args.command == 'versions':
            for key, value in linux_version(args.label).items():
                print(f'{key}={value}')
            return 0
        if args.command == 'appimage-tools':
            return appimage_tools(args)
        if args.command == 'appimage-sources':
            return appimage_sources(args)
        types = load(args.associations)
        if args.command == 'check':
            # The plist is compared with a list whose every type is known
            found = findings(types) or macos_findings(types, args.plist)
            for line in found:
                print(f'desktop_installers: {line}')
            if found:
                return 1
            photos = sum(1 for kind, _ in types.values() if kind == 'photo')
            print(f'{args.associations.name}: {photos} photo and {len(types) - photos} video extensions, each with its '
                  f'Linux and macOS type; {args.plist.name} declares them')
            return 0
        found = findings(types)
        if found:
            for line in found:
                print(f'desktop_installers: {line}')
            return 1
        if args.command == 'macos':
            macos_write(types, args.plist)
            print(f'{args.plist}: document types written')
            return 0
        if args.command == 'inno':
            write_inno(types, args.out)
            print(f'{args.out}: {len(types)} extensions')
            return 0
        if args.command == 'windows':
            return windows(args, types)
        if args.command == 'appimage':
            return appimage(args, types)
        return linux(args, types)
    except (Problem, OSError, ValueError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        print(f'desktop_installers: {error}')
        return 2 if isinstance(error, OSError) else 1


if __name__ == '__main__':
    sys.exit(main())
