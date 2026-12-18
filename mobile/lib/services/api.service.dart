import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart';
import 'package:immich_mobile/desktop/platform/desktop_device.dart';
import 'package:immich_mobile/domain/models/store.model.dart';
import 'package:immich_mobile/domain/services/pairing/big_screen_headers.dart';
import 'package:immich_mobile/entities/store.entity.dart';
import 'package:immich_mobile/extensions/platform_extensions.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/infrastructure/repositories/settings.repository.dart';
import 'package:immich_mobile/utils/debug_print.dart';
import 'package:immich_mobile/utils/url_helper.dart';
import 'package:logging/logging.dart';
import 'package:openapi/api.dart';

class ApiService {
  final ApiClient _apiClient = ApiClient(basePath: '');

  late UsersApi usersApi;
  late AuthenticationApi authenticationApi;
  late AuthenticationApi oAuthApi;
  late AlbumsApi albumsApi;
  late AssetsApi assetsApi;
  late SearchApi searchApi;
  late ServerApi serverInfoApi;
  // ignore: unused-code
  late MapApi mapApi;
  late PartnersApi partnersApi;
  late PeopleApi peopleApi;
  late SharedLinksApi sharedLinksApi;
  late SyncApi syncApi;
  // ignore: unused-code
  late SystemConfigApi systemConfigApi;
  late ActivitiesApi activitiesApi;
  // ignore: unused-code
  late DownloadApi downloadApi;
  late TrashApi trashApi;
  late StacksApi stacksApi;
  late ViewsApi viewApi;
  // ignore: unused-code
  late MemoriesApi memoriesApi;
  late SessionsApi sessionsApi;
  late TagsApi tagsApi;
  late PasskeysApi passkeysApi;
  late ConfigPublicApi configPublicApi;

  ApiService() {
    // The below line ensures that the api clients are initialized when the service is instantiated
    // This is required to avoid late initialization errors when the clients are access before the endpoint is resolved
    setEndpoint('');
  }
  final _log = Logger("ApiService");

  Future<void> updateHeaders() async {
    await NetworkRepository.setHeaders(getNativeHeaders(), getServerUrls());
    _apiClient.client = NetworkRepository.client;
  }

  void setEndpoint(String endpoint) {
    _apiClient.basePath = endpoint;
    _apiClient.client = NetworkRepository.client;
    usersApi = UsersApi(_apiClient);
    authenticationApi = AuthenticationApi(_apiClient);
    oAuthApi = AuthenticationApi(_apiClient);
    albumsApi = AlbumsApi(_apiClient);
    assetsApi = AssetsApi(_apiClient);
    serverInfoApi = ServerApi(_apiClient);
    searchApi = SearchApi(_apiClient);
    mapApi = MapApi(_apiClient);
    partnersApi = PartnersApi(_apiClient);
    peopleApi = PeopleApi(_apiClient);
    sharedLinksApi = SharedLinksApi(_apiClient);
    syncApi = SyncApi(_apiClient);
    systemConfigApi = SystemConfigApi(_apiClient);
    activitiesApi = ActivitiesApi(_apiClient);
    downloadApi = DownloadApi(_apiClient);
    trashApi = TrashApi(_apiClient);
    stacksApi = StacksApi(_apiClient);
    viewApi = ViewsApi(_apiClient);
    memoriesApi = MemoriesApi(_apiClient);
    sessionsApi = SessionsApi(_apiClient);
    tagsApi = TagsApi(_apiClient);
    passkeysApi = PasskeysApi(_apiClient);
    configPublicApi = ConfigPublicApi(_apiClient);
  }

  Future<String> resolveAndSetEndpoint(String serverUrl) async {
    final endpoint = await resolveEndpoint(serverUrl);
    setEndpoint(endpoint);

    // Save in local database for next startup
    await Store.put(StoreKey.serverEndpoint, endpoint);
    return endpoint;
  }

  /// Takes a server URL and attempts to resolve the API endpoint.
  ///
  /// Input: [schema://]host[:port][/path]
  ///  schema - optional (default: https)
  ///  host   - required
  ///  port   - optional (default: based on schema)
  ///  path   - optional
  Future<String> resolveEndpoint(String serverUrl) async {
    final url = normalizeServerUrl(serverUrl);
    try {
      return await _resolveEndpoint(url);
    } on ServerRedirectException catch (redirect) {
      if (!redirect.isHttpsUpgrade) {
        rethrow;
      }
      return _resolveEndpoint(Uri.parse(url).replace(scheme: 'https').toString());
    }
  }

  Future<String> _resolveEndpoint(String baseUrl) async {
    String url = baseUrl;

    // Check for /.well-known/immich
    final wellKnownEndpoint = await _getWellKnownEndpoint(url);
    if (wellKnownEndpoint.isNotEmpty) {
      url = normalizeServerUrl(wellKnownEndpoint);
    }

    if (!await _isEndpointAvailable(url)) {
      throw ApiException(503, "Server is not reachable");
    }

    // Otherwise, assume the URL provided is the api endpoint
    return url;
  }

  Future<bool> _isEndpointAvailable(String serverUrl) async {
    final endpoint = serverUrl.endsWith('/api') ? serverUrl : '$serverUrl/api';

    // Probe with a throwaway client so the shared client keeps pointing at the active endpoint
    final probeClient = ApiClient(basePath: endpoint)..client = NetworkRepository.client;

    try {
      await ServerApi(probeClient).pingServer().timeout(const Duration(seconds: 5));
    } on TimeoutException catch (_) {
      return false;
    } on SocketException catch (_) {
      return false;
    } catch (error, stackTrace) {
      _log.severe("Error while checking server availability", error, stackTrace);
      return false;
    }
    return true;
  }

  /// The most redirects of the well-known file followed on the same server
  static const _maxSameServerRedirects = 5;

  Future<String> _getWellKnownEndpoint(String baseUrl) async {
    try {
      // Immuch360: a redirect that stays on the same server (scheme, host and port), such as the relative Location of
      // a reverse proxy, is followed, a few times at most; one to another server is asked about at sign in
      var url = Uri.parse("$baseUrl/.well-known/immich");
      Response res;
      var redirects = 0;
      while (true) {
        final request = Request('GET', url)..followRedirects = false;
        res = await NetworkRepository.client
            .send(request)
            .then(Response.fromStream)
            .timeout(const Duration(seconds: 5));

        final location = res.headers['location'];
        if (!res.isRedirect || location == null) {
          break;
        }
        final target = url.resolve(location);
        if (target.origin != url.origin) {
          throw ServerRedirectException(url, target);
        }
        if (++redirects > _maxSameServerRedirects) {
          dPrint(() => "Too many redirects of /.well-known/immich at $baseUrl");
          return "";
        }
        url = target;
      }

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final endpoint = data['api']['endpoint'].toString();

        if (endpoint.startsWith('/')) {
          // Full URL is relative to base
          return "$baseUrl$endpoint";
        }
        return endpoint;
      }
    } on ServerRedirectException {
      rethrow;
    } catch (e) {
      dPrint(() => "Could not locate /.well-known/immich at $baseUrl");
    }

    return "";
  }

  Future<void> setDeviceInfoHeader() async {
    final DeviceInfoPlugin deviceInfoPlugin = DeviceInfoPlugin();

    // A big screen named by the phone that signed it in, or by its own device name (sign in with your phone)
    final bigScreen = getDeviceHeaders();
    if (bigScreen.isNotEmpty) {
      bigScreen.forEach(authenticationApi.apiClient.addDefaultHeader);
      return;
    }
    if (Platform.isIOS) {
      final iosInfo = await deviceInfoPlugin.iosInfo;
      authenticationApi.apiClient.addDefaultHeader('deviceModel', iosInfo.utsname.machine);
      authenticationApi.apiClient.addDefaultHeader('deviceType', 'iOS');
    } else if (Platform.isAndroid) {
      final androidInfo = await deviceInfoPlugin.androidInfo;
      authenticationApi.apiClient.addDefaultHeader('deviceModel', androidInfo.model);
      authenticationApi.apiClient.addDefaultHeader('deviceType', 'Android');
    } else if (CurrentPlatform.isDesktop) {
      authenticationApi.apiClient.addDefaultHeader('deviceModel', desktopDeviceModel);
      authenticationApi.apiClient.addDefaultHeader('deviceType', desktopDeviceType());
    } else {
      authenticationApi.apiClient.addDefaultHeader('deviceModel', 'Unknown');
      authenticationApi.apiClient.addDefaultHeader('deviceType', 'Unknown');
    }
  }

  static List<String> getServerUrls() {
    final urls = <String>[];
    final serverEndpoint = Store.tryGet(StoreKey.serverEndpoint);
    if (serverEndpoint != null && serverEndpoint.isNotEmpty) {
      urls.add(serverEndpoint);
    }
    final network = SettingsRepository.instance.appConfig.network;
    final localEndpoint = network.localEndpoint;
    if (localEndpoint != null && localEndpoint.isNotEmpty) {
      urls.add(localEndpoint);
    }
    for (final url in network.externalEndpointList) {
      if (url.isNotEmpty) {
        urls.add(url);
      }
    }
    return urls;
  }

  static Map<String, String> getRequestHeaders() {
    return SettingsRepository.instance.appConfig.network.customHeaders;
  }

  /// The device headers of a big screen with a name (StoreKey.pairingScreenLabel), for every stack: the server names
  /// the session after them (big_screen_headers.dart). None on the phones.
  static Map<String, String> getDeviceHeaders() => bigScreenDeviceHeaders(
    label: Store.tryGet(StoreKey.pairingScreenLabel),
    os: CurrentPlatform.isDesktop ? desktopDeviceType() : 'Android',
  );

  /// What the native clients (and the computers' stack) add to every request: the custom headers, and a big screen's
  /// device headers
  static Map<String, String> getNativeHeaders() => {...getDeviceHeaders(), ...getRequestHeaders()};

  ApiClient get apiClient => _apiClient;
}

class ServerRedirectException implements Exception {
  final Uri from;
  final Uri to;

  const ServerRedirectException(this.from, this.to);

  bool get isHttpsUpgrade => from.isScheme('http') && to == from.replace(scheme: 'https', userInfo: '');
}
