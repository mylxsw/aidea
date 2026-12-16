import 'dart:convert';
import 'package:flutter_agent_harness/harness.dart';
import 'package:flutter_agent_harness/policy_host.dart' show digest;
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
    this.modes = const {},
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
  final Map<String, ApprovalMode> modes;
  ApprovalMode modeFor(String name) => requiresConfirmation('$id:$name')
      ? ApprovalMode.ask
      : modes[name] ?? ApprovalMode.ask;
  final String? command, cwd, url;
  final List<String> args, secretEnv;

  /// Only templates, e.g. `Bearer ${TOKEN}`.
  final Map<String, String> headers;
  // The keychain, editor and probe cache must agree on transport identity.
  String get sourceId => digest(source);
  String get snapshot => digest(toJson());
  String slot(String key, String version) =>
      'mcp.$id.$sourceId.${version.isEmpty ? '' : '$version.'}$key';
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
    return {
      ...source,
      'id': id,
      'enabled': enabled,
      if (modes.isNotEmpty)
        'modes': modes.map((k, v) => MapEntry(k, modeFor(k).name)),
    };
  }

  // The editor imports one server per draft. Never silently drop other servers
  // or copy literal environment secrets into the persisted configuration.
  factory McpServer.importJson(Json json, {Map<String, String>? values}) {
    final servers = json['mcpServers'];
    if (servers != null) {
      final entry = (servers as Json).entries.single;
      json = {...entry.value as Json, 'id': entry.key};
    }
    // Treat every imported value as private, including innocuous LANG.
    // Only variable names can reach the serializable server descriptor.
    final env = Map<String, String>.from(json['env'] ?? {});
    if (env.isNotEmpty) {
      if (values == null || env.values.any((value) => value.isEmpty)) {
        throw const FormatException('请检查环境变量');
      }
      values.addAll(env);
      json = {
        ...json,
        'secretEnv': {
          ...List<String>.from(json['secretEnv'] ?? []),
          ...env.keys,
        }.toList(),
      };
    }
    return McpServer.fromJson({
      ...json,
      'type': switch (json['type']) {
        'http' => 'streamable-http',
        null => json.containsKey('command') ? 'stdio' : 'streamable-http',
        final value => value,
      },
    });
  }

  factory McpServer.fromJson(Json j) => McpServer(
    j['id'],
    j['type'] == 'streamable-http'
        ? McpType.streamableHttp
        : McpType.values.byName(j['type']),
    enabled: j['enabled'] ?? true,
    modes: Map<String, String>.from(
      j['modes'] ?? {},
    ).map((k, v) => MapEntry(k, ApprovalMode.values.byName(v))),
    command: j['command'],
    args: List<String>.from(j['args'] ?? []),
    cwd: j['cwd'],
    url: j['url'],
    headers: Map<String, String>.from(j['headers'] ?? {}),
    secretEnv: List<String>.from(j['secretEnv'] ?? []),
  );
  McpServer toggle(bool value) =>
      McpServer.fromJson({...toJson(), 'enabled': value});
}

const toolLabels = <String, (String, String)>{
  'read_file': ('读取文件', '只读查看工作区里的文件'),
  'list_dir': ('浏览文件夹', '列出文件夹内的项目'),
  'search_text': ('搜索文本', '在工作区文件中查找内容'),
  'glob_files': ('查找文件', '按名称或路径匹配文件'),
  'ask_user': ('询问你', '需要时向你提问'),
  'write_file': ('写入文件', '新建或替换工作区里的文件'),
  'edit_file': ('编辑文件', '修改文件里的指定内容'),
  'delete_file': ('删除文件', '移除工作区里的文件'),
  'run_command': ('终端命令', '在工作区里运行命令'),
  'run_shell': ('运行脚本', '在工作区执行 Shell 脚本'),
  'calendar': ('日历', '创建或修改日程 · 未接入'),
  'mail': ('邮件', '发送邮件 · 未接入'),
};

bool requiresConfirmation(String id) => RegExp(
  r'calendar|mail|send_message|日历|邮件',
  caseSensitive: false,
).hasMatch(id);

extension ApprovalLabel on ApprovalMode {
  String get label => switch (this) {
    ApprovalMode.auto => '自动',
    ApprovalMode.ask => '需确认',
    ApprovalMode.deny => '停用',
  };
}

/// A local template is written only on explicit save. Existing Skills remain read-only.
class SkillDraft {
  SkillDraft(this.name, this.triggers, this.steps, this.tools, {this.summary});
  // Files created before the separate description field used the tags as description.
  final String? summary;
  String get description => summary ?? triggers.join('、');
  static List<String>? readTriggers(
    String header,
    String name,
    String description,
  ) {
    final prefix =
        '---\nname: ${jsonEncode(name)}\ndescription: ${jsonEncode(description)}\ntriggers: ';
    if (!header.startsWith(prefix)) return null;
    final end = header.indexOf('\n---\n', prefix.length);
    if (end < 0 || end > 8192) return null;
    try {
      final tags = jsonDecode(header.substring(prefix.length, end));
      if (tags is List &&
          tags.isNotEmpty &&
          tags.every(
            (v) =>
                v is String &&
                v.trim().isNotEmpty &&
                !v.contains(RegExp(r'[\r\n]')),
          ) &&
          tags.join('、').length <= 1024) {
        return tags.cast<String>();
      }
    } on FormatException {
      // Unknown formats stay read-only.
    }
    return null;
  }

  final String name;
  final List<String> triggers, steps;
  final Set<String> tools;
  String get markdown => [
    '---',
    'name: ${jsonEncode(name)}',
    'description: ${jsonEncode(description)}',
    if (summary != null) 'triggers: ${jsonEncode(triggers)}',
    '---',
    '',
    for (final (i, step) in steps.indexed) '${i + 1}. $step',
    '',
    '可用工具：${tools.isEmpty ? "无" : tools.join("、")}',
    '',
  ].join('\n');
  void validate() {
    if (name.length > 64 ||
        !RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(name)) {
      throw StateError('名称请使用小写英文、数字和连字符');
    }
    if (description.trim().isEmpty ||
        description.length > 1024 ||
        description.contains(RegExp(r'[\r\n]'))) {
      throw StateError('请填写一句话说明（最多 1024 字）');
    }
    if (triggers.isEmpty ||
        steps.isEmpty ||
        triggers.join('、').length > 1024 ||
        [
          ...triggers,
          ...steps,
        ].any((v) => v.trim().isEmpty || v.contains(RegExp(r'[\r\n]'))) ||
        !builtInTools.containsAll(tools)) {
      throw StateError('请填写触发说法和步骤');
    }
  }
}
