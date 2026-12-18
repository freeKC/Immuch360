// .github/desktop/openapi_generator_jar.py, the jar of the OpenAPI generator for the code generation of the workflows:
// from the Actions cache when it is there, else from Maven Central with spaced attempts, so that a refusal of Maven
// Central (HTTP 429, "Your ip has exceeded rate limits": Desktop 50290544280, 50321835927 and 50340710091, Android lab
// 50332246220) no longer fails the code generation; put where the generator looks for it. Here with a fake Maven
// Central in the test.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'ci_scripts.dart';

const _script = 'openapi_generator_jar.py';
const _version = '7.26.0';
const _jarPath = '/maven2/org/openapitools/openapi-generator-cli/$_version/openapi-generator-cli-$_version.jar';

void main() {
  late Directory root;
  late String package;
  late String cache;
  late HttpServer maven;
  late List<String> asked;
  // The statuses of the next answers of the fake Maven Central, whatever was asked; 200 once they are used up
  late List<int> refusals;
  late String published;
  final jar = utf8.encode('PK the generator $_version');
  final jarSha1 = sha1.convert(jar).toString();

  setUp(() async {
    root = Directory.systemTemp.createTempSync('immuch360_openapi_jar_');
    File(p.join(root.path, 'open-api', 'openapitools.json'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{"spaces": 2, "generator-cli": {"version": "$_version"}}');
    // The package where mise installs it, under node_modules
    package = p.join(root.path, 'cli', 'lib', 'node_modules', '@openapitools', 'openapi-generator-cli');
    File(p.join(package, 'main.js')).createSync(recursive: true);
    cache = p.join(root.path, 'cache');
    asked = [];
    refusals = [];
    published = jarSha1;
    maven = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    maven.listen((request) async {
      asked.add(request.uri.path);
      final response = request.response;
      if (refusals.isNotEmpty) {
        response
          ..statusCode = refusals.removeAt(0)
          ..headers.set('retry-after', '0')
          ..write('Your ip has exceeded rate limits. Find out more here https://central.sonatype.org/faq/429-error/');
      } else if (request.uri.path == '$_jarPath.sha1') {
        response.write(published);
      } else if (request.uri.path == _jarPath) {
        response.add(jar);
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });
  });

  tearDown(() async {
    await maven.close(force: true);
    root.deleteSync(recursive: true);
  });

  Future<ScriptRun> place() {
    final config = p.join(root.path, 'open-api', 'openapitools.json');
    final environment = {'IMMUCH360_MAVEN_URL': 'http://127.0.0.1:${maven.port}/maven2', 'IMMUCH360_JAR_PAUSE': '0'};
    return runCiScriptAsync(_script, [
      '--cache',
      cache,
      '--cli',
      p.join(root.path, 'cli'),
      '--config',
      config,
    ], environment: environment);
  }

  File placed() => File(p.join(package, 'versions', '$_version.jar'));

  group('openapi_generator_jar', skip: skipCiScripts, () {
    test('refused twice (429): downloaded at the third attempt, kept for the cache, put in place', () async {
      refusals = [429, 429];
      final run = await place();
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('attempt 1 of 4 failed (HTTP 429: Your ip has exceeded rate limits.'));
      expect(run.output, contains('attempt 2 of 4 failed (HTTP 429'));
      expect(run.output, contains('${jar.length} bytes at attempt 3 of 4, SHA-1 $jarSha1 as published'));
      expect(placed().readAsBytesSync(), jar);
      expect(File(p.join(cache, '$_version.jar')).readAsBytesSync(), jar);
      expect(File(p.join(cache, '$_version.jar.sha1')).readAsStringSync().trim(), jarSha1);
    });

    test('in the cache: put in place, Maven Central never asked', () async {
      Directory(cache).createSync();
      File(p.join(cache, '$_version.jar')).writeAsBytesSync(jar);
      File(p.join(cache, '$_version.jar.sha1')).writeAsStringSync('$jarSha1\n');
      final run = await place();
      expect(run.exitCode, 0, reason: '$run');
      expect(run.output, contains('the jar from the Actions cache, ${jar.length} bytes, SHA-1 $jarSha1'));
      expect(asked, isEmpty);
      expect(placed().readAsBytesSync(), jar);
    });

    test('a jar of the cache that is not the one kept with its SHA-1 is downloaded again', () async {
      Directory(cache).createSync();
      File(p.join(cache, '$_version.jar')).writeAsStringSync('cut short');
      File(p.join(cache, '$_version.jar.sha1')).writeAsStringSync('$jarSha1\n');
      final run = await place();
      expect(run.exitCode, 0, reason: '$run');
      expect(asked, contains(_jarPath));
      expect(placed().readAsBytesSync(), jar);
      expect(File(p.join(cache, '$_version.jar')).readAsBytesSync(), jar);
    });

    test('refused at every attempt: the step fails with the reason, nothing put in place nor kept', () async {
      refusals = [for (var i = 0; i < 8; i++) 429];
      final run = await place();
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('attempt 4 of 4 failed (HTTP 429'));
      expect(placed().existsSync(), isFalse);
      expect(File(p.join(cache, '$_version.jar')).existsSync(), isFalse);
    });

    test('a jar whose SHA-1 is not the published one is never put in place', () async {
      published = '0' * 40;
      final run = await place();
      expect(run.exitCode, 1, reason: '$run');
      expect(run.output, contains('SHA-1 $jarSha1 of ${jar.length} bytes, ${'0' * 40} published'));
      expect(placed().existsSync(), isFalse);
      expect(File(p.join(cache, '$_version.jar')).existsSync(), isFalse);
    });
  });
}
