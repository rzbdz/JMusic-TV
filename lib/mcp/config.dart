// MCP server config model: persisted in the `mcp` field of prefs.json.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// IPv4 addresses of this device's non-loopback interfaces, private LAN
/// addresses first. Empty when the interfaces can't be listed.
Future<List<String>> lanIpv4Addresses() async {
  try {
    final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    final addrs = <String>[];
    for (final i in ifaces) {
      for (final a in i.addresses) {
        if (!a.isLoopback && !a.isLinkLocal) addrs.add(a.address);
      }
    }
    int rank(String ip) {
      final parts = ip.split('.').map(int.tryParse).toList();
      if (parts.length != 4 || parts.any((p) => p == null)) return 3;
      final a = parts[0]!, b = parts[1]!;
      if (a == 10 ||
          (a == 192 && b == 168) ||
          (a == 172 && b >= 16 && b <= 31)) {
        return 0;
      }
      return 1;
    }

    addrs.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      return r != 0 ? r : a.compareTo(b);
    });
    return addrs;
  } catch (_) {
    return const [];
  }
}

class McpConfig {
  const McpConfig({
    this.enabled = false,
    this.port = defaultPort,
    this.lazyLoading = true,
    this.readOnly = false,
    this.requireAuth = false,
    this.token = '',
    this.lan = false,
  });

  static const int defaultPort = 18888;

  /// Whether the local MCP server is enabled (listening on 127.0.0.1:[port]).
  final bool enabled;

  /// Listening port (1024–65535).
  final int port;

  /// Lazy mode: when on, tools/list exposes only core tools + the discover/call meta tools,
  /// and extended tools are discovered and unlocked on demand; when off, every tool the current source supports is exposed.
  final bool lazyLoading;

  /// Read-only safe mode: blocks tools that modify remote/user data (editing or deleting playlists, posting comments, like/dislike, etc.).
  final bool readOnly;

  /// Whether Bearer token auth is required.
  final bool requireAuth;

  /// Bearer token; generated automatically if empty when auth is enabled.
  final String token;

  /// Whether to listen on all IPv4 interfaces so other devices on the LAN can
  /// connect. Always requires a Bearer token; see [normalized].
  final bool lan;

  /// Returns a copy that satisfies the LAN invariants: LAN access always
  /// requires a Bearer token, generating one when missing. The plain
  /// constructor and `const` instances are left as written; every entry point
  /// that persists or applies a config goes through this.
  McpConfig normalized() {
    if (!lan) return this;
    if (requireAuth && token.isNotEmpty) return this;
    return McpConfig(
      enabled: enabled,
      port: port,
      lazyLoading: lazyLoading,
      readOnly: readOnly,
      requireAuth: true,
      token: token.isEmpty ? generateToken() : token,
      lan: true,
    );
  }

  /// Loopback endpoint for clients on this device.
  String get endpointUrl => 'http://127.0.0.1:$port/mcp';

  /// Endpoint for clients on other devices, using this device's LAN address.
  String endpointUrlOn(String host) => 'http://$host:$port/mcp';

  McpConfig copyWith({
    bool? enabled,
    int? port,
    bool? lazyLoading,
    bool? readOnly,
    bool? requireAuth,
    String? token,
    bool? lan,
  }) => McpConfig(
    enabled: enabled ?? this.enabled,
    port: (port ?? this.port).clamp(1024, 65535),
    lazyLoading: lazyLoading ?? this.lazyLoading,
    readOnly: readOnly ?? this.readOnly,
    requireAuth: requireAuth ?? this.requireAuth,
    token: token ?? this.token,
    lan: lan ?? this.lan,
  ).normalized();

  factory McpConfig.fromJson(Object? raw) {
    if (raw is! Map) return const McpConfig();
    final portRaw = raw['port'];
    final parsedPort = portRaw is num
        ? portRaw.toInt()
        : int.tryParse('$portRaw') ?? defaultPort;
    return McpConfig(
      enabled: raw['enabled'] == true,
      port: parsedPort.clamp(1024, 65535),
      lazyLoading: raw['lazyLoading'] != false,
      readOnly: raw['readOnly'] == true,
      requireAuth: raw['requireAuth'] == true,
      token: raw['token'] is String ? raw['token'] as String : '',
      lan: raw['lan'] == true,
    ).normalized();
  }

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'port': port,
    'lazyLoading': lazyLoading,
    'readOnly': readOnly,
    'requireAuth': requireAuth,
    'token': token,
    'lan': lan,
  };

  /// Generates a random 32-digit hex token.
  static String generateToken() {
    final rng = Random.secure();
    final sb = StringBuffer();
    for (var i = 0; i < 16; i++) {
      sb.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  /// Streamable HTTP client config snippet (works for Cursor / Antigravity / Claude, etc.).
  /// Pass [host] (this device's LAN address) for a LAN-enabled config so the
  /// snippet points at an address a client on another device can reach.
  String httpClientConfigJson({String? host}) {
    final server = <String, Object?>{
      'url': lan && host != null && host.isNotEmpty
          ? endpointUrlOn(host)
          : endpointUrl,
      if (requireAuth && token.isNotEmpty)
        'headers': {'Authorization': 'Bearer $token'},
    };
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {'yesplaymusic': server},
    });
  }

  /// stdio bridge client config snippet (for clients that only support stdio; can wake the app automatically).
  String stdioBridgeConfigJson({
    String bridgeScript = 'bin/ypm_mcp_bridge.dart',
  }) {
    final args = <String>[
      'run',
      bridgeScript,
      '--port',
      '$port',
      if (requireAuth && token.isNotEmpty) ...['--token', token],
    ];
    return const JsonEncoder.withIndent('  ').convert({
      'mcpServers': {
        'yesplaymusic': {'command': 'dart', 'args': args},
      },
    });
  }

  @override
  bool operator ==(Object other) =>
      other is McpConfig &&
      other.enabled == enabled &&
      other.port == port &&
      other.lazyLoading == lazyLoading &&
      other.readOnly == readOnly &&
      other.requireAuth == requireAuth &&
      other.token == token &&
      other.lan == lan;

  @override
  int get hashCode => Object.hash(
    enabled,
    port,
    lazyLoading,
    readOnly,
    requireAuth,
    token,
    lan,
  );
}
