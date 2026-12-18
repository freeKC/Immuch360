import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:immich_mobile/infrastructure/repositories/network.repository.dart';
import 'package:immich_mobile/services/api.service.dart';

// Upstream pull request 33477 asks before following a redirect of the server address at sign in. A reverse proxy that
// answers /.well-known/immich with a relative Location on the same server (what the Android lab's fake server does,
// release 44) is not another server: the address resolves as before, without a question that would only come back.
void main() {
  List<Request> serve(Map<String, Response Function()> routes) {
    final requests = <Request>[];
    NetworkRepository.client = MockClient((request) async {
      requests.add(request);
      return routes[request.url.toString()]?.call() ?? Response('', 404);
    });
    return requests;
  }

  Response redirect(String location) => Response('', 302, headers: {'location': location}, isRedirect: true);

  test('a relative redirect of the well-known file on the same server is followed', () async {
    final requests = serve({
      'http://immich.test/.well-known/immich': () => redirect('/lab/well-known/immich'),
      'http://immich.test/lab/well-known/immich': () => Response('{"api":{"endpoint":"/api"}}', 200),
      'http://immich.test/api/server/ping': () => Response('{"res":"pong"}', 200),
    });

    expect(await ApiService().resolveEndpoint('http://immich.test'), 'http://immich.test/api');
    expect(
      requests.where((request) => request.url.path.contains('well-known')).every((r) => !r.followRedirects),
      isTrue,
    );
  });

  test('a redirect that leaves the server after a hop on it is still asked about', () async {
    serve({
      'http://immich.test/.well-known/immich': () => redirect('/moved'),
      'http://immich.test/moved': () => redirect('https://other.test/.well-known/immich'),
    });

    await expectLater(
      ApiService().resolveEndpoint('http://immich.test'),
      throwsA(isA<ServerRedirectException>().having((e) => e.to.origin, 'to', 'https://other.test')),
    );
  });

  test('a loop of redirects on the same server ends, as a server without the well-known file', () async {
    final requests = serve({
      'http://immich.test/.well-known/immich': () => redirect('/a'),
      'http://immich.test/a': () => redirect('/.well-known/immich'),
      'http://immich.test/api/server/ping': () => Response('{"res":"pong"}', 200),
    });

    // As a server whose well-known file is missing: the address typed is taken as it is
    expect(await ApiService().resolveEndpoint('http://immich.test'), 'http://immich.test');
    expect(requests.where((request) => request.url.path != '/api/server/ping'), hasLength(6));
  });
}
