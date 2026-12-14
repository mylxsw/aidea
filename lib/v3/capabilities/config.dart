import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/local_capabilities.dart'
    show validMcpSource;

enum ApprovalMode { auto, ask, deny }

// The composer counts the same built-ins that can be toggled in Settings.
const readTools = {
  'read_file',
  'list_dir',
  'search_text',
  'glob_files',
  'ask_user',
};
const builtInTools = {
  ...readTools,
  'write_file',
  'edit_file',
  'delete_file',
  'run_command',
  'run_shell',
};

enum McpType { stdio, streamableHttp, sse }

class McpServer {
  const McpServer(
    this.id,
    this.type, {
    this.enabled = true,
    this.command,
    this.args = const [],
    this.cwd,
    this.url,
    this.headers = const {},
    this.secretEnv = const [],
  });
  final String id;
  final McpType type;
  final bool enabled;
  final String? command, cwd, url;
  final List<String> args, secretEnv;

  /// Only templates, e.g. `Bearer ${TOKEN}`.
  final Map<String, String> headers;
  Json get source => {
    'type': type == McpType.streamableHttp ? 'streamable-http' : type.name,
    'secretEnv': secretEnv,
    if (type == McpType.stdio) ...{
      'command': command,
      'args': args,
      if (cwd != null) 'cwd': cwd,
    } else ...{
      'url': url,
      'headers': headers,
    },
  };
  Json toJson() {
    if (!RegExp(r'^[a-z0-9][a-z0-9_-]{0,47}$').hasMatch(id) ||
        !validMcpSource(source) ||
        [?command, ...args].any(
          (a) => RegExp(
            r'(?:(?:^|[-_?& ])(?:api[-_]?key|token|secret|password|authorization)(?:=|:| |$)|bearer +|://[^/]*@)',
            caseSensitive: false,
          ).hasMatch(a),
        ) ||
        (url != null && Uri.parse(url!).hasQuery) ||
        headers.values.any(
          (v) => !RegExp(
            r'^(?:(?:Bearer|Basic) )?\$\{[A-Za-z_][A-Za-z0-9_]*\}$',
          ).hasMatch(v),
        )) {
      throw const FormatException('MCP 配置无效，请通过 secretEnv 引用请求头值');
    }
    return {...source, 'id': id, 'enabled': enabled};
  }

  factory McpServer.fromJson(Json j) => McpServer(
    j['id'],
    j['type'] == 'streamable-http'
        ? McpType.streamableHttp
        : McpType.values.byName(j['type']),
    enabled: j['enabled'],
    command: j['command'],
    args: List<String>.from(j['args'] ?? []),
    cwd: j['cwd'],
    url: j['url'],
    headers: Map<String, String>.from(j['headers'] ?? {}),
    secretEnv: List<String>.from(j['secretEnv']),
  );
  McpServer toggle(bool value) =>
      McpServer.fromJson({...toJson(), 'enabled': value});
}
