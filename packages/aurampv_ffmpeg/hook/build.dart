import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const List<String> _prebuiltLibs = [
  'avfilter',
  'avformat',
  'avcodec',
  'swscale',
  'swresample',
  'SvtAv1Enc',
  'dav1d',
  'avutil',
  'z',
];

String _resolvePrebuiltSubdir(OS targetOS, Architecture targetArch) {
  if (targetOS == OS.linux) {
    if (targetArch == Architecture.x64) return 'linux-x86_64';
  } else if (targetOS == OS.android) {
    if (targetArch == Architecture.arm64) return 'android-arm64-v8a';
    if (targetArch == Architecture.x64) return 'android-x86_64';
    if (targetArch == Architecture.arm) return 'android-armeabi-v7a';
  }
  throw BuildError(message: '[aurampv_ffmpeg] 不支持的架构: ${targetOS.name}/${targetArch.name}');
}

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) {
      return;
    }

    final packageName = input.packageName;
    final codeConfig = input.config.code;
    final targetOS = codeConfig.targetOS;
    final targetArch = codeConfig.targetArchitecture;
    final prebuiltSubdir = _resolvePrebuiltSubdir(targetOS, targetArch);

    final prebuiltDir = input.packageRoot.resolve('prebuilt/$prebuiltSubdir/');
    final libDir = prebuiltDir.resolve('lib/');
    final includeDir = prebuiltDir.resolve('include/');
    final libFiles = _prebuiltLibs.map((it) => libDir.resolve('lib$it.a')).toList(growable: false);

    final missingArchives = libFiles.where((it) => !File.fromUri(it).existsSync()).map((it) => it.pathSegments.last);
    if (missingArchives.isNotEmpty) {
      throw BuildError(
        message:
            '[aurampv_ffmpeg] 缺少 FFmpeg 预编译静态库: '
            '$libDir 目录下缺失文件 ${missingArchives.join(',')}\n'
            '请使用 "./scripts/build_ffmpeg.sh" 编译并放到正确目录下。'
      );
    }

    final versionScriptUri = input.packageRoot.resolve('src/aurampv_ffmpeg.ver');

    final libraries = <String>[
      ..._prebuiltLibs,
      if (targetOS == OS.linux) ...['pthread', 'm', 'dl'],
      if (targetOS == OS.android) ...['log', 'm'],
    ];

    final cbuilder = CBuilder.library(
      name: packageName,
      assetName: '${packageName}_bindings_generated.dart',
      sources: ['src/aurampv_ffmpeg.c'],
      includes: ['src', includeDir.toFilePath()],
      libraryDirectories: [libDir.toFilePath()],
      libraries: libraries,
      std: 'c11',
      pic: true,
      linkModePreference: LinkModePreference.dynamic,
      flags: [
        '-Wall',
        '-Wextra',
        '-Wno-unused-parameter',
        '-fvisibility=hidden',
        '-Wl,--exclude-libs,ALL',
        '-Wl,--version-script=${versionScriptUri.toFilePath()}',
        '-Wl,-Bsymbolic',
      ],
    );

    await cbuilder.run(
      input: input,
      output: output,
      logger: Logger('')
        ..level = Level.ALL
        ..onRecord.listen((record) => stdout.writeln(record.message)),
    );

    output.dependencies.addAll([
      versionScriptUri,
      ...libFiles,
    ]);
  });
}
