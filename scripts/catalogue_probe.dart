import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:path/path.dart' as p;
import 'package:studio_music_sources/studio_music_sources.dart';

Future<void> main(List<String> args) async {
  final declaration =
      jsonDecode(File('workspace.paths.json').readAsStringSync()) as Map;
  final artifacts = p.normalize(
    p.absolute((declaration['paths'] as Map)['artifacts'] as String),
  );
  final directory = p.normalize(
    p.absolute(
      args
              .where((value) => value.startsWith('--evidence-dir='))
              .map((value) => value.substring(15))
              .firstOrNull ??
          p.join(artifacts, 'windows-batch5', 'verification'),
    ),
  );
  if (!p.isWithin(artifacts, directory)) {
    throw ArgumentError(
      'Catalogue evidence must stay within declared artifacts',
    );
  }
  await Directory(directory).create(recursive: true);
  const host = 'rss.marketingtools.apple.com';
  final results = <Map<String, Object?>>[];
  for (final family in ['default', 'IPv4', 'IPv6']) {
    stdout.writeln('Catalogue GET diagnostic: $family');
    final clock = Stopwatch()..start();
    final row = <String, Object?>{
      'family': family,
      'startedAt': DateTime.now().toUtc().toIso8601String(),
      'method': 'GET through the fixed CatalogueClient.appleChart',
      'connectTimeoutMs': 8000,
      'receiveTimeoutMs': 15000,
    };
    final http = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 15),
      ),
    );
    if (family != 'default') {
      http.httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => HttpClient()
          ..connectionFactory = (uri, proxyHost, proxyPort) async {
            if (proxyHost != null) {
              throw StateError('Explicit family probe cannot select a proxy');
            }
            final addresses = await InternetAddress.lookup(
              uri.host,
              type: family == 'IPv4'
                  ? InternetAddressType.IPv4
                  : InternetAddressType.IPv6,
            ).timeout(const Duration(seconds: 8));
            row['resolvedAddresses'] = addresses
                .map((address) => address.address)
                .toList();
            if (addresses.isEmpty) {
              throw const SocketException('No address for requested family');
            }
            row['selectedAddress'] = addresses.first.address;
            row['tlsServerName'] = addresses.first.host;
            return uri.scheme == 'https'
                ? SecureSocket.startConnect(addresses.first, uri.port)
                : Socket.startConnect(addresses.first, uri.port);
          },
      );
    }
    http.interceptors.add(
      InterceptorsWrapper(
        onResponse: (response, handler) {
          row['httpStatus'] = response.statusCode;
          row['responseCharacters'] = '${response.data}'.length;
          row['responseElapsedMs'] = clock.elapsedMilliseconds;
          handler.next(response);
        },
        onError: (error, handler) {
          row['transportType'] = error.type.name;
          row['transportMessage'] = '${error.error ?? error.message}';
          row['httpStatus'] = error.response?.statusCode;
          handler.next(error);
        },
      ),
    );
    final client = CatalogueClient(http: http);
    final token = CancelToken();
    try {
      final songs = await client
          .appleChart(cancelToken: token)
          .timeout(
            const Duration(seconds: 28),
            onTimeout: () {
              token.cancel('diagnostic total budget');
              throw const SourceException(
                'timeout',
                'Diagnostic total budget exceeded',
              );
            },
          );
      row['success'] = songs.isNotEmpty;
      row['songs'] = songs.length;
      row['firstCatalogueId'] = songs.firstOrNull?.id;
    } catch (error) {
      row['success'] = false;
      row['reason'] = '$error';
      if (error is SourceException) row['kind'] = error.kind;
    } finally {
      client.dispose();
    }
    row['elapsedMs'] = clock.elapsedMilliseconds;
    results.add(row);
    stdout.writeln(jsonEncode(row));
  }
  final lookupClock = Stopwatch()..start();
  Map<String, Object?> dns;
  try {
    final addresses = await InternetAddress.lookup(host)
        .timeout(const Duration(seconds: 8));
    dns = {
      'addresses': [
        for (final address in addresses)
          {'family': address.type.name, 'address': address.address},
      ],
      'elapsedMs': lookupClock.elapsedMilliseconds,
    };
  } catch (error) {
    dns = {'reason': '$error', 'elapsedMs': lookupClock.elapsedMilliseconds};
  }
  final evidence = <String, Object?>{
    'phase': 'catalogue-probe',
    'platform': Platform.operatingSystem,
    'checkedAt': DateTime.now().toUtc().toIso8601String(),
    'success': results.first['success'] == true,
    'host': host,
    'runs': results,
    'dns': dns,
    'policy':
        'No network configuration, proxy or TLS verification changed; '
        'explicit address families are diagnostics only. No credentials, '
        'request headers or response contents retained.',
    'uiRegression': 'This diagnostic does not replace the native UI check',
  };
  final encoded = const JsonEncoder.withIndent('  ').convert(evidence);
  final stamp = '${evidence['checkedAt']}'.replaceAll(RegExp('[:.]'), '-');
  await File(p.join(directory, 'catalogue-probe-$stamp.json'))
      .writeAsString(encoded);
  await File(p.join(directory, 'catalogue-probe.json')).writeAsString(encoded);
  exit(evidence['success'] == true ? 0 : 1);
}
