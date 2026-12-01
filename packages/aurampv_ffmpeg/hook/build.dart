import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:logging/logging.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

String _resolvePrebuiltSubdir(OS targetOS, Architecture targetArch) {
  if (targetOS == OS.linux && targetArch == Architecture.x64) {
    return 'linux-x86_64';
  }
  if (targetOS == OS.android) {
    return switch (targetArch) {
      Architecture.arm64 => 'android-arm64-v8a',
      Architecture.x64 => 'android-x86_64',
      Architecture.arm => 'android-armeabi-v7a',
      _ => throw UnsupportedError(
        'aurampv_ffmpeg 不支持该 Android 架构: ${targetArch.name}',
      ),
    };
  }
  throw UnsupportedError(
    'aurampv_ffmpeg 仅支持 Linux x64 与 Android，当前目标: ${targetOS.name}/${targetArch.name}',
  );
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
    final avcodecArchive = File.fromUri(libDir.resolve('libavcodec.a'));

    if (!avcodecArchive.existsSync()) {
      final targetArg = targetOS == OS.android ? 'android' : 'linux';
      throw StateError(
        'Missing prebuilt static FFmpeg libraries in ${prebuiltDir.toFilePath()}.\n'
        'Please run "./scripts/build_ffmpeg.sh $targetArg" and copy '
        'scripts/build/output/$prebuiltSubdir/{include,lib} to '
        '${prebuiltDir.toFilePath()}.',
      );
    }

    final versionScriptUri = input.packageRoot.resolve('src/aurampv_ffmpeg.ver');
    final hasSvtAv1 = File.fromUri(libDir.resolve('libSvtAv1Enc.a')).existsSync();
    final hasDav1d = File.fromUri(libDir.resolve('libdav1d.a')).existsSync();
    final hasZlib = File.fromUri(libDir.resolve('libz.a')).existsSync();

    final libraries = <String>[
      'avfilter',
      'avformat',
      'avcodec',
      'swscale',
      'swresample',
      if (hasSvtAv1) 'SvtAv1Enc',
      if (hasDav1d) 'dav1d',
      'avutil',
      if (hasZlib || targetOS == OS.android) 'z',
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
      libDir.resolve('libavfilter.a'),
      libDir.resolve('libavformat.a'),
      libDir.resolve('libavcodec.a'),
      libDir.resolve('libswscale.a'),
      libDir.resolve('libswresample.a'),
      libDir.resolve('libavutil.a'),
      if (hasSvtAv1) libDir.resolve('libSvtAv1Enc.a'),
      if (hasDav1d) libDir.resolve('libdav1d.a'),
      if (hasZlib) libDir.resolve('libz.a'),
    ]);
  });
}
