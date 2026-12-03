import type { PluginKind, PluginPackage } from '../../api/types';
import pythonWin from '../../../../resources/vendor/python/python-runtime.json';
import pythonMacArm from '../../../../resources/vendor/python/python-runtime-macos-arm64.json';
import pythonMacIntel from '../../../../resources/vendor/python/python-runtime-macos-x64.json';
import androidWin from '../../../../resources/vendor/scrcpy-manifest.json';
import androidMacArm from '../../../../resources/vendor/scrcpy-manifest-macos-arm64.json';
import androidMacIntel from '../../../../resources/vendor/scrcpy-manifest-macos-x64.json';
import powershell from '../../../../resources/vendor/powershell-plugin.json';

function packageInfo(manifest: {version:string; url:string; sha256:string}, inner: string): PluginPackage {
  return {version:manifest.version, url:manifest.url, digest:manifest.sha256, algorithm:'sha256', inner};
}
export type Target = 'windows-x64' | 'windows-arm64' | 'macos-x64' | 'macos-arm64';
export const packages: Record<PluginKind, Partial<Record<Target,PluginPackage>>> = {
  python: {
    'windows-x64': packageInfo(pythonWin,'tools'),
    'macos-arm64': packageInfo(pythonMacArm,pythonMacArm.directory),
    'macos-x64': packageInfo(pythonMacIntel,pythonMacIntel.directory),
  },
  android: {
    'windows-x64': packageInfo(androidWin,androidWin.archive.replace(/\.zip$/,'')),
    'macos-arm64': packageInfo(androidMacArm,androidMacArm.directory),
    'macos-x64': packageInfo(androidMacIntel,androidMacIntel.directory),
  },
  powershell: {
    'windows-x64': packageInfo({...powershell.packages.x64,version:powershell.version},''),
    'windows-arm64': packageInfo({...powershell.packages.arm64,version:powershell.version},''),
  },
};
