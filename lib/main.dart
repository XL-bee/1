import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 🔒 不跳过证书校验（严格 TLS）
  NetworkEnhancer.enabled = true;
  HttpOverrides.global = AiHttpOverrides();
  runApp(const AiAiApp());
}

// 👑 官方云端地址
const String kApiBase = 'https://nameless-limit-c211.3911529751.workers.dev';

// 👑 玩家角色上传/分享地址（可改成另一个 Worker 域名；默认同 Worker 独立路由）
const String kUploadApiBase = kApiBase;

// ================= 网络增强：DoH 强制解析 + IP 直连（默认开启） =================
class NetworkEnhancer {
  static bool enabled = true;
  static final Map<String, String> _ipCache = {};
  static final Map<String, DateTime> _expCache = {};

  static Future<String?> resolve(String host) async {
    if (!enabled) return null;
    if (InternetAddress.tryParse(host) != null) return host;
    final cachedExp = _expCache[host];
    if (cachedExp != null && cachedExp.isAfter(DateTime.now())) {
      final ip = _ipCache[host];
      if (ip != null) return ip;
    }

    // 直接用 IP 的 DoH 端点，避免本地 DNS 污染
    final endpoints = [
      'https://1.1.1.1/dns-query?name=$host&type=A',
      'https://8.8.8.8/resolve?name=$host&type=A',
      'https://223.5.5.5/resolve?name=$host&type=A',
      'https://1.12.12.12/resolve?name=$host&type=A',
    ];

    for (final ep in endpoints) {
      try {
        final res = await http
            .get(Uri.parse(ep), headers: {'accept': 'application/dns-json'})
            .timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          final ans = data['Answer'] as List?;
          if (ans != null) {
            for (final item in ans) {
              if (item['type'] == 1 && item['data'] is String) {
                final ip = item['data'] as String;
                if (InternetAddress.tryParse(ip) != null) {
                  _ipCache[host] = ip;
                  _expCache[host] = DateTime.now().add(const Duration(minutes: 10));
                  return ip;
                }
              }
            }
          }
        }
      } catch (_) {}
    }
    return null;
  }
}

class AiHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    // 严格证书校验：不设置 badCertificateCallback
    client.connectionFactory = (Uri uri, String? proxyHost, int? proxyPort) async {
      if (proxyHost != null) {
        return Socket.startConnect(proxyHost, proxyPort ?? 1080);
      }
      if (!NetworkEnhancer.enabled) {
        return Socket.startConnect(uri.host, uri.port);
      }
      if (InternetAddress.tryParse(uri.host) != null) {
        return Socket.startConnect(uri.host, uri.port);
      }
      final ip = await NetworkEnhancer.resolve(uri.host);
      if (ip != null) {
        try {
          return await Socket.startConnect(ip, uri.port).timeout(const Duration(seconds: 6));
        } catch (_) {
          // 解析 IP 连接失败则回退系统解析
        }
      }
      return Socket.startConnect(uri.host, uri.port);
    };
    return client;
  }
}

class AiAiApp extends StatelessWidget {
  const AiAiApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '爱Ai',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: Colors.black,
        appBarTheme: const AppBarTheme(backgroundColor: Colors.black, elevation: 0),
        colorScheme: const ColorScheme.dark(primary: Colors.blueAccent),
      ),
      home: const MainScreen(),
    );
  }
}

// ================= 数据模型 =================
class AiConfig {
  String id, name, apiUrl, apiKey, model;
  int dailyLimit;
  AiConfig({required this.id, required this.name, this.apiUrl = '', this.apiKey = '', this.model = '', this.dailyLimit = 0});
  bool get isBuiltIn => apiUrl.isEmpty;
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'apiUrl': apiUrl, 'apiKey': apiKey, 'model': model, 'dailyLimit': dailyLimit};
  factory AiConfig.fromJson(Map<String, dynamic> json) => AiConfig(id: json['id'] ?? '', name: json['name'] ?? '', apiUrl: json['apiUrl'] ?? '', apiKey: json['apiKey'] ?? '', model: json['model'] ?? '', dailyLimit: json['dailyLimit'] ?? 0);
}

class AiRole {
  String id, name, userCall, systemPrompt, avatarUrl, memory, worldView;
  bool allowWebSearch;
  Map<String, String> expressions;
  AiRole({
    required this.id,
    required this.name,
    required this.userCall,
    required this.systemPrompt,
    required this.avatarUrl,
    required this.expressions,
    this.memory = '',
    this.worldView = '',
    this.allowWebSearch = true,
  });
  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'userCall': userCall,
        'systemPrompt': systemPrompt,
        'avatarUrl': avatarUrl,
        'expressions': expressions,
        'memory': memory,
        'worldView': worldView,
        'allowWebSearch': allowWebSearch,
      };
  factory AiRole.fromJson(Map<String, dynamic> json) => AiRole(
        id: json['id'] ?? '',
        name: json['name'] ?? '',
        userCall: json['userCall'] ?? '',
        systemPrompt: json['systemPrompt'] ?? '',
        avatarUrl: json['avatarUrl'] ?? '',
        expressions: Map<String, String>.from(json['expressions'] ?? {}),
        memory: json['memory'] ?? '',
        worldView: json['worldView'] ?? '',
        allowWebSearch: json['allowWebSearch'] ?? true,
      );
}

class ChatMessage {
  String role, content, time;
  String? senderName, thinking, imageData;
  ChatMessage({required this.role, required this.content, this.senderName, this.thinking, this.imageData, required this.time});
  Map<String, dynamic> toJson() => {'role': role, 'content': content, 'senderName': senderName, 'thinking': thinking, 'imageData': imageData, 'time': time};
  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        role: json['role'] ?? 'user',
        content: json['content'] ?? '',
        senderName: json['senderName'],
        thinking: json['thinking'],
        imageData: json['imageData'],
        time: json['time'] ?? '',
      );
}

class ChatSession {
  String id, title;
  bool isGroup;
  List<String> memberIds;
  List<ChatMessage> messages;
  ChatSession({required this.id, required this.title, required this.isGroup, required this.memberIds, required this.messages});
  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'isGroup': isGroup, 'memberIds': memberIds, 'messages': messages.map((m) => m.toJson()).toList()};
  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
        id: json['id'] ?? '',
        title: json['title'] ?? '',
        isGroup: json['isGroup'] ?? false,
        memberIds: List<String>.from(json['memberIds'] ?? []),
        messages: (json['messages'] as List? ?? []).map((m) => ChatMessage.fromJson(m)).toList(),
      );
}

// ================= 主界面 =================
class MainScreen extends StatefulWidget {
  const MainScreen({super.key});
  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  String _userId = '';
  List<AiRole> _roles = [];
  List<ChatSession> _sessions = [];
  int _currentSessionIndex = -1;
  int _currentTab = 0;
  String? _currentExpr;
  AiConfig? _currentAiConfig;
  bool _isFaceToFace = false;
  bool _isDarkMode = true;
  bool _isLiquidGlass = false;
  bool _isFakeThinkingEnabled = true;
  bool _isNetEnhance = true;
  int? _fakeThinkingLimit = 150;

  @override
  void initState() {
    super.initState();
    _initUser();
    _loadData();
  }

  Future<void> _initUser() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    _userId = prefs.getString('userId') ?? 'user_${DateTime.now().millisecondsSinceEpoch}';
    prefs.setString('userId', _userId);
  }

  Future<void> _loadData() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _isDarkMode = prefs.getBool('isDark') ?? true;
      _isLiquidGlass = prefs.getBool('isGlass') ?? false;
      _isFaceToFace = prefs.getBool('isFaceToFace') ?? false;
      _isFakeThinkingEnabled = prefs.getBool('isFakeThinking') ?? true;
      _isNetEnhance = prefs.getBool('isNetEnhance') ?? true;
      NetworkEnhancer.enabled = _isNetEnhance;
      _fakeThinkingLimit = prefs.getInt('fakeThinkingLimit') ?? 150;

      String? aiConfigStr = prefs.getString('currentAiConfig');
      if (aiConfigStr != null) {
        _currentAiConfig = AiConfig.fromJson(jsonDecode(aiConfigStr));
        if (_currentAiConfig!.id != 'custom') {
          _currentAiConfig!.apiUrl = '';
          _currentAiConfig!.apiKey = '';
        }
      }

      String? rStr = prefs.getString('roles_data');
      if (rStr != null) {
        _roles = (jsonDecode(rStr) as List).map((e) => AiRole.fromJson(e)).toList();
      } else {
        _roles = [
          AiRole(
            id: '1',
            name: '白子',
            userCall: '老师',
            systemPrompt: '你是砂狼白子，阿拜多斯高中二年级生。用中文简短回复。必须在末尾加上[表情:xxx]标签。',
            worldView: '基沃托斯，阿拜多斯自治区。',
            avatarUrl: '',
            expressions: {},
          )
        ];
      }

      String? sStr = prefs.getString('sessions_data');
      if (sStr != null) {
        _sessions = (jsonDecode(sStr) as List).map((e) => ChatSession.fromJson(e)).toList();
      } else if (_roles.isNotEmpty) {
        _sessions.add(ChatSession(id: 'session_${_roles.first.id}', title: _roles.first.name, isGroup: false, memberIds: [_roles.first.id], messages: []));
      }

      final coveredRoleIds = <String>{};
      for (final s in _sessions) {
        if (!s.isGroup) coveredRoleIds.addAll(s.memberIds);
      }
      for (final r in _roles) {
        if (!coveredRoleIds.contains(r.id)) {
          _sessions.add(ChatSession(id: 'session_${r.id}', title: r.name, isGroup: false, memberIds: [r.id], messages: []));
        }
      }
      _sessions.removeWhere((s) => !s.isGroup && s.memberIds.isEmpty);
      final savedIdx = prefs.getInt('currentSessionIndex') ?? 0;
      _currentSessionIndex = _sessions.isEmpty ? -1 : savedIdx.clamp(0, _sessions.length - 1);
    });
  }

  Future<void> _saveData() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool('isDark', _isDarkMode);
    await prefs.setBool('isGlass', _isLiquidGlass);
    await prefs.setBool('isFaceToFace', _isFaceToFace);
    await prefs.setBool('isFakeThinking', _isFakeThinkingEnabled);
    await prefs.setBool('isNetEnhance', _isNetEnhance);
    NetworkEnhancer.enabled = _isNetEnhance;
    if (_fakeThinkingLimit != null) await prefs.setInt('fakeThinkingLimit', _fakeThinkingLimit!);
    await prefs.setInt('currentSessionIndex', _currentSessionIndex);
    await prefs.setString('roles_data', jsonEncode(_roles.map((r) => r.toJson()).toList()));
    if (_currentAiConfig != null) await prefs.setString('currentAiConfig', jsonEncode(_currentAiConfig!.toJson()));
    await prefs.setString('sessions_data', jsonEncode(_sessions.map((s) => s.toJson()).toList()));
  }

  String get _globalBgImage {
    if (!_isFaceToFace || _currentSessionIndex < 0 || _sessions[_currentSessionIndex].isGroup) return '';
    final session = _sessions[_currentSessionIndex];
    if (session.memberIds.isEmpty) return '';
    AiRole? role;
    for (final r in _roles) {
      if (r.id == session.memberIds.first) {
        role = r;
        break;
      }
    }
    if (role == null || role.expressions.isEmpty) return '';
    if (_currentExpr != null && role.expressions.containsKey(_currentExpr)) return role.expressions[_currentExpr]!;
    return role.expressions.values.first;
  }

  Image _buildImage(String url, {BoxFit fit = BoxFit.cover, Alignment alignment = Alignment.center}) {
    if (url.startsWith('data:image')) {
      try {
        return Image.memory(base64Decode(url.split(',').last), fit: fit, alignment: alignment);
      } catch (_) {}
    }
    return Image.network(
      url,
      fit: fit,
      alignment: alignment,
      errorBuilder: (_, __, ___) => Container(
        color: Colors.grey.withOpacity(0.3),
        child: const Icon(Icons.broken_image, color: Colors.grey),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final baseTheme = _isDarkMode
        ? ThemeData.dark().copyWith(
            scaffoldBackgroundColor: Colors.black,
            appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, elevation: 0, foregroundColor: Colors.white),
          )
        : ThemeData.light().copyWith(
            scaffoldBackgroundColor: Colors.white,
            appBarTheme: const AppBarTheme(backgroundColor: Colors.transparent, elevation: 0, foregroundColor: Colors.black),
          );

    Widget navBar = BottomNavigationBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      type: BottomNavigationBarType.fixed,
      selectedItemColor: _isDarkMode ? Colors.lightBlueAccent : Colors.blueAccent,
      unselectedItemColor: _isDarkMode ? Colors.white70 : Colors.black54,
      currentIndex: _currentTab,
      onTap: (i) => setState(() => _currentTab = i),
      items: const [
        BottomNavigationBarItem(icon: Icon(Icons.chat_bubble_outline), activeIcon: Icon(Icons.chat), label: '聊天'),
        BottomNavigationBarItem(icon: Icon(Icons.campaign_outlined), activeIcon: Icon(Icons.campaign), label: '公告'),
        BottomNavigationBarItem(icon: Icon(Icons.people_outline), activeIcon: Icon(Icons.people), label: '角色'),
        BottomNavigationBarItem(icon: Icon(Icons.settings_outlined), activeIcon: Icon(Icons.settings), label: '设置'),
      ],
    );

    if (_isLiquidGlass) {
      navBar = ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
          child: Container(
            decoration: BoxDecoration(
              color: _isDarkMode ? Colors.black.withOpacity(0.35) : Colors.white.withOpacity(0.65),
              border: Border(top: BorderSide(color: _isDarkMode ? Colors.white12 : Colors.black12)),
            ),
            child: navBar,
          ),
        ),
      );
    } else {
      navBar = Container(
        color: _isDarkMode ? const Color(0xFF1E1E1E) : Colors.white,
        child: navBar,
      );
    }

    return Theme(
      data: baseTheme,
      child: Scaffold(
        extendBody: _isLiquidGlass,
        body: SafeArea(
          child: Stack(
            children: [
              if (_isLiquidGlass) ...[
                Positioned(
                  top: -90,
                  left: -70,
                  child: Container(
                    width: 260,
                    height: 260,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [Colors.blueAccent.withOpacity(0.30), Colors.transparent]),
                    ),
                  ),
                ),
                Positioned(
                  bottom: 80,
                  right: -80,
                  child: Container(
                    width: 280,
                    height: 280,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(colors: [Colors.purpleAccent.withOpacity(0.25), Colors.transparent]),
                    ),
                  ),
                ),
              ],
              if (_globalBgImage.isNotEmpty)
                Positioned.fill(bottom: 0, child: _buildImage(_globalBgImage, fit: BoxFit.contain, alignment: Alignment.bottomCenter)),
              IndexedStack(index: _currentTab, children: [_buildChatTab(), _buildNoticeTab(), _buildRolesTab(), _buildSettingsTab()]),
            ],
          ),
        ),
        bottomNavigationBar: navBar,
      ),
    );
  }

  Widget _buildChatTab() {
    return Column(
      children: [
        AppBar(
          backgroundColor: Colors.transparent,
          title: _currentSessionIndex >= 0
              ? DropdownButton<String>(
                  value: _sessions[_currentSessionIndex].id,
                  isExpanded: true,
                  dropdownColor: _isDarkMode ? const Color(0xFF2A2A2A) : Colors.white,
                  style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black, fontSize: 16),
                  iconEnabledColor: _isDarkMode ? Colors.white : Colors.black,
                  underline: const SizedBox(),
                  items: _sessions
                      .map((s) => DropdownMenuItem(
                            value: s.id,
                            child: Text(s.title, style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                          ))
                      .toList(),
                  onChanged: (val) {
                    setState(() {
                      _currentSessionIndex = _sessions.indexWhere((s) => s.id == val);
                      _currentExpr = null;
                    });
                    _saveData();
                  },
                )
              : const Text('暂无会话'),
          actions: [
            if (_currentSessionIndex >= 0)
              IconButton(
                tooltip: '清空聊天记录',
                icon: const Icon(Icons.delete_sweep_outlined),
                onPressed: _clearCurrentChat,
              ),
            IconButton(icon: const Icon(Icons.group_add), onPressed: _openCreateGroupChat),
          ],
        ),
        Expanded(
          child: _currentSessionIndex == -1
              ? const Center(child: Text('请前往云端市场下载角色'))
              : ChatView(
                  key: ValueKey(_sessions[_currentSessionIndex].id),
                  session: _sessions[_currentSessionIndex],
                  roles: _roles,
                  aiConfig: _currentAiConfig,
                  userId: _userId,
                  isDarkMode: _isDarkMode,
                  isLiquidGlass: _isLiquidGlass,
                  isFakeThinking: _isFakeThinkingEnabled,
                  fakeThinkingLimit: _fakeThinkingLimit,
                  onSave: _saveData,
                  onExprChanged: (expr) {
                    setState(() => _currentExpr = expr);
                  },
                ),
        ),
      ],
    );
  }

  Future<void> _clearCurrentChat() async {
    if (_currentSessionIndex < 0) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
        title: Text('清空聊天记录', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
        content: Text('确定清空当前会话的全部聊天记录吗？此操作不可恢复。', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black87)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('清空')),
        ],
      ),
    );
    if (ok == true) {
      setState(() {
        _sessions[_currentSessionIndex].messages.clear();
        _currentExpr = null;
      });
      await _saveData();
    }
  }

  Widget _buildNoticeTab() {
    return Column(
      children: [
        AppBar(
          title: const Text('📢 公告'),
          actions: [IconButton(icon: const Icon(Icons.refresh), onPressed: () => setState(() {}))],
        ),
        Expanded(
          child: FutureBuilder<http.Response>(
            future: http.get(Uri.parse('$kApiBase/api/notice')).timeout(const Duration(seconds: 10)),
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              final int? code = snapshot.data?.statusCode;
              if (snapshot.hasError || code != 200) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(24, 40, 24, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Colors.orangeAccent, size: 64),
                      const SizedBox(height: 16),
                      const Text(
                        '⚠️ 无法连接服务（仅警告，未强制屏蔽）',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Colors.orangeAccent),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      Text(
                        '本应用《爱Ai》及其 AI 生成服务、角色库功能，不面向中国大陆地区提供服务。\n\n'
                        '根据您所在司法辖区的相关法律法规（包括但不限于未成年人保护相关规定），本服务不符合当地要求。\n\n'
                        '如果您位于中国大陆，请自行停止使用并卸载。\n\n'
                        '开发者不承担因违反上述规定使用本应用而产生的任何法律责任。\n\n'
                        '提示：可在「设置 → 网络增强」保持开启（DoH 强制解析），或使用可用的国际网络后点击刷新。',
                        style: TextStyle(fontSize: 14, height: 1.6, color: _isDarkMode ? Colors.white70 : Colors.black87),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                );
              }
              return SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Text(
                  utf8.decode(snapshot.data!.bodyBytes),
                  style: TextStyle(fontSize: 16, height: 1.5, color: _isDarkMode ? Colors.white : Colors.black),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildRolesTab() {
    return Column(
      children: [
        AppBar(
          title: const Text('🎭 我的角色'),
          actions: [
            IconButton(
              tooltip: '新建角色',
              icon: const Icon(Icons.person_add_alt_1),
              onPressed: () => _openRoleEditor(),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.cloud_download),
                      label: const Text('官方云端市场'),
                      onPressed: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (c) => const RoleStorePage()));
                        _loadData();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.public),
                      label: const Text('玩家分享库'),
                      onPressed: () async {
                        await Navigator.push(context, MaterialPageRoute(builder: (c) => const RoleStorePage(initialTab: 1)));
                        _loadData();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.file_upload_outlined),
                  label: const Text('导入 JSON 角色卡到本地'),
                  onPressed: _importRoleJsonDialog,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.all(10),
            itemCount: _roles.length,
            itemBuilder: (context, i) {
              final r = _roles[i];
              return Card(
                color: (_isDarkMode ? const Color(0xFF2A2A2A) : Colors.white).withOpacity(_isLiquidGlass ? 0.72 : 1.0),
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundImage: r.avatarUrl.isNotEmpty ? _buildImage(r.avatarUrl).image : null,
                    child: r.avatarUrl.isEmpty ? const Icon(Icons.person) : null,
                  ),
                  title: Text(r.name, style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                  subtitle: Text('称呼: ${r.userCall}', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black54)),
                  trailing: PopupMenuButton<String>(
                    iconColor: _isDarkMode ? Colors.white70 : Colors.black54,
                    onSelected: (v) {
                      if (v == 'chat') {
                        _openOrCreateRoleSession(r);
                      } else if (v == 'edit') {
                        _openRoleEditor(r);
                      } else if (v == 'upload') {
                        _uploadRoleToCommunity(r);
                      } else if (v == 'delete') {
                        _deleteRole(r);
                      }
                    },
                    itemBuilder: (c) => const [
                      PopupMenuItem(value: 'chat', child: Text('打开对话')),
                      PopupMenuItem(value: 'edit', child: Text('编辑角色')),
                      PopupMenuItem(value: 'upload', child: Text('上传到玩家分享库')),
                      PopupMenuItem(value: 'delete', child: Text('删除角色卡')),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  void _openOrCreateRoleSession(AiRole r) {
    int idx = _sessions.indexWhere((s) => !s.isGroup && s.memberIds.length == 1 && s.memberIds.first == r.id);
    if (idx == -1) {
      _sessions.add(ChatSession(id: 'session_${r.id}', title: r.name, isGroup: false, memberIds: [r.id], messages: []));
      idx = _sessions.length - 1;
    }
    setState(() {
      _currentSessionIndex = idx;
      _currentTab = 0;
      _currentExpr = null;
    });
    _saveData();
  }

  Future<void> _uploadRoleToCommunity(AiRole r) async {
    final defaultName = '${r.name}_${DateTime.now().millisecondsSinceEpoch}.json'.replaceAll(RegExp(r'[\\/:*?"<>| ]'), '_');
    final nameCtrl = TextEditingController(text: defaultName);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
        title: Text('上传角色到玩家分享库', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('将角色「${r.name}」上传到玩家分享区，管理员审核后可转入官方库。', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black87)),
            const SizedBox(height: 10),
            TextField(
              controller: nameCtrl,
              style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black),
              decoration: const InputDecoration(labelText: '云端文件名 (以 .json 结尾)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('上传')),
        ],
      ),
    );
    if (ok != true) return;
    String filename = nameCtrl.text.trim();
    if (filename.isEmpty) return;
    if (!filename.endsWith('.json')) filename += '.json';
    filename = filename.replaceAll(RegExp(r'[\\/:*?"<>| ]'), '_');
    try {
      final res = await http.post(
        Uri.parse('$kUploadApiBase/api/community_roles/${Uri.encodeComponent(filename)}'),
        headers: {
          'Content-Type': 'application/json',
          'X-User-Id': _userId,
        },
        body: jsonEncode(r.toJson()),
      ).timeout(const Duration(seconds: 20));
      if (res.statusCode == 200) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('上传成功，可在玩家分享库查看')));
      } else if (res.statusCode == 429) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('今日上传次数已达上限')));
      } else {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('上传失败: ${res.statusCode}')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('上传失败: $e')));
    }
  }

  Future<void> _deleteRole(AiRole r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
        title: Text('删除角色卡', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
        content: Text('确定删除角色「${r.name}」吗？相关私聊会话也会被删除。', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black87)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _roles.removeWhere((x) => x.id == r.id);
      _sessions.removeWhere((s) => !s.isGroup && s.memberIds.contains(r.id));
      for (final s in _sessions) {
        if (s.isGroup && s.memberIds.contains(r.id)) {
          s.memberIds.remove(r.id);
          s.title = '群聊(${s.memberIds.length}人)';
        }
      }
      _sessions.removeWhere((s) => s.isGroup && s.memberIds.isEmpty);
      if (_sessions.isEmpty) {
        _currentSessionIndex = -1;
      } else if (_currentSessionIndex >= _sessions.length) {
        _currentSessionIndex = _sessions.length - 1;
      }
    });
    await _saveData();
  }

  void _openRoleEditor([AiRole? role]) {
    final nameCtrl = TextEditingController(text: role?.name ?? '');
    final callCtrl = TextEditingController(text: role?.userCall ?? '主人');
    final sysCtrl = TextEditingController(text: role?.systemPrompt ?? '');
    final worldCtrl = TextEditingController(text: role?.worldView ?? '');
    final memCtrl = TextEditingController(text: role?.memory ?? '');
    final avatarCtrl = TextEditingController(text: role?.avatarUrl ?? '');
    final textStyle = TextStyle(color: _isDarkMode ? Colors.white : Colors.black);
    final labelStyle = TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black54);

    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
        title: Text(role == null ? '新建角色' : '编辑角色', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
        content: SizedBox(
          width: double.maxFinite,
          height: 430,
          child: SingleChildScrollView(
            child: Column(
              children: [
                TextField(controller: nameCtrl, style: textStyle, decoration: InputDecoration(labelText: '角色名称 *', labelStyle: labelStyle)),
                TextField(controller: callCtrl, style: textStyle, decoration: InputDecoration(labelText: '怎么称呼你', labelStyle: labelStyle)),
                TextField(controller: sysCtrl, style: textStyle, maxLines: 5, decoration: InputDecoration(labelText: '角色设定 systemPrompt *', labelStyle: labelStyle)),
                TextField(controller: worldCtrl, style: textStyle, maxLines: 3, decoration: InputDecoration(labelText: '世界观', labelStyle: labelStyle)),
                TextField(controller: memCtrl, style: textStyle, maxLines: 2, decoration: InputDecoration(labelText: '长期记忆', labelStyle: labelStyle)),
                TextField(controller: avatarCtrl, style: textStyle, decoration: InputDecoration(labelText: '头像URL (可空)', labelStyle: labelStyle)),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              final sys = sysCtrl.text.trim();
              if (name.isEmpty || sys.isEmpty) return;
              setState(() {
                if (role == null) {
                  final id = DateTime.now().millisecondsSinceEpoch.toString();
                  final newRole = AiRole(
                    id: id,
                    name: name,
                    userCall: callCtrl.text.trim(),
                    systemPrompt: sys,
                    avatarUrl: avatarCtrl.text.trim(),
                    expressions: {},
                    memory: memCtrl.text.trim(),
                    worldView: worldCtrl.text.trim(),
                  );
                  _roles.add(newRole);
                  _sessions.add(ChatSession(id: 'session_$id', title: name, isGroup: false, memberIds: [id], messages: []));
                  _currentSessionIndex = _sessions.length - 1;
                } else {
                  role.name = name;
                  role.userCall = callCtrl.text.trim();
                  role.systemPrompt = sys;
                  role.avatarUrl = avatarCtrl.text.trim();
                  role.memory = memCtrl.text.trim();
                  role.worldView = worldCtrl.text.trim();
                  for (final s in _sessions) {
                    if (!s.isGroup && s.memberIds.contains(role.id)) s.title = name;
                  }
                }
              });
              _saveData();
              Navigator.pop(c);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _importRoleJsonDialog() {
    final ctrl = TextEditingController();
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
        title: Text('导入角色 JSON', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
        content: SizedBox(
          width: double.maxFinite,
          height: 280,
          child: TextField(
            controller: ctrl,
            maxLines: null,
            expands: true,
            style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black),
            decoration: const InputDecoration(
              hintText: '粘贴角色卡 JSON 内容，例如 {"name":"砂狼白子",...}',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              try {
                final decoded = jsonDecode(ctrl.text.trim());
                final Map<String, dynamic> map = decoded is Map<String, dynamic> ? decoded : Map<String, dynamic>.from(decoded);
                final newRole = AiRole.fromJson(map);
                if (newRole.name.isEmpty || newRole.systemPrompt.isEmpty) {
                  throw Exception('缺少 name 或 systemPrompt');
                }
                newRole.id = DateTime.now().millisecondsSinceEpoch.toString();
                setState(() {
                  _roles.add(newRole);
                  _sessions.add(ChatSession(id: 'session_${newRole.id}', title: newRole.name, isGroup: false, memberIds: [newRole.id], messages: []));
                  _currentSessionIndex = _sessions.length - 1;
                });
                _saveData();
                Navigator.pop(c);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('角色导入成功')));
              } catch (e) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('JSON 解析失败: $e')));
              }
            },
            child: const Text('导入'),
          ),
        ],
      ),
    );
  }

  Widget _buildSettingsTab() {
    final cardColor = (_isDarkMode ? const Color(0xFF222222) : Colors.white).withOpacity(_isLiquidGlass ? 0.72 : 1.0);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text('大模型配置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
        Card(
          color: cardColor,
          child: ListTile(
            title: Text('当前 AI 引擎', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
            subtitle: Text(_currentAiConfig?.name ?? '未配置，请点击选择', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black54)),
            trailing: Icon(Icons.arrow_forward_ios, size: 16, color: _isDarkMode ? Colors.white70 : Colors.black54),
            onTap: _openAiConfigDialog,
          ),
        ),
        const SizedBox(height: 12),
        const Text('网络设置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
        Card(
          color: cardColor,
          child: Column(
            children: [
              SwitchListTile(
                title: Text('网络增强 (DoH 强制解析)', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                subtitle: Text('默认开启：绕过本地 DNS 污染，直连解析 IP 并严格校验 TLS', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black54)),
                value: _isNetEnhance,
                onChanged: (v) {
                  setState(() => _isNetEnhance = v);
                  NetworkEnhancer.enabled = v;
                  _saveData();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text('界面设置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
        Card(
          color: cardColor,
          child: Column(
            children: [
              SwitchListTile(
                title: Text('夜间模式', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                value: _isDarkMode,
                onChanged: (v) {
                  setState(() => _isDarkMode = v);
                  _saveData();
                },
              ),
              SwitchListTile(
                title: Text('液态玻璃', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                value: _isLiquidGlass,
                onChanged: (v) {
                  setState(() => _isLiquidGlass = v);
                  _saveData();
                },
              ),
              SwitchListTile(
                title: Text('面对面模式', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                value: _isFaceToFace,
                onChanged: (v) {
                  setState(() => _isFaceToFace = v);
                  _saveData();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Text('智能设置', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.blueAccent)),
        Card(
          color: cardColor,
          child: SwitchListTile(
            title: Text('伪深度思考 (内心戏)', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
            value: _isFakeThinkingEnabled,
            onChanged: (v) {
              setState(() => _isFakeThinkingEnabled = v);
              _saveData();
            },
          ),
        ),
      ],
    );
  }

  void _openAiConfigDialog() {
    showDialog(
      context: context,
      builder: (c) => DefaultTabController(
        length: 2,
        child: AlertDialog(
          backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
          title: Text('选择 AI 引擎', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
          content: SizedBox(
            width: double.maxFinite,
            height: 400,
            child: Column(
              children: [
                TabBar(
                  labelColor: _isDarkMode ? Colors.lightBlueAccent : Colors.blueAccent,
                  unselectedLabelColor: _isDarkMode ? Colors.white70 : Colors.black54,
                  indicatorColor: _isDarkMode ? Colors.lightBlueAccent : Colors.blueAccent,
                  tabs: const [Tab(text: '内置 AI'), Tab(text: '自定义 AI')],
                ),
                Expanded(child: TabBarView(children: [_buildBuiltInAiList(c), _buildCustomAiForm(c)])),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBuiltInAiList(BuildContext dialogContext) {
    return FutureBuilder<http.Response>(
      future: http.get(Uri.parse('$kApiBase/api/builtin_ai')).timeout(const Duration(seconds: 10)),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) return const Center(child: CircularProgressIndicator());
        if (snapshot.hasError || snapshot.data?.statusCode != 200) {
          return Center(child: Text('获取失败，请检查网络', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black87)));
        }
        List<dynamic> list = jsonDecode(utf8.decode(snapshot.data!.bodyBytes));
        if (list.isEmpty) return Center(child: Text('管理员暂未配置', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black87)));
        return ListView.builder(
          itemCount: list.length,
          itemBuilder: (context, i) {
            AiConfig ai = AiConfig.fromJson(list[i]);
            return ListTile(
              title: Text(ai.name, style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
              subtitle: Text('今日全服额度: ${ai.dailyLimit == 0 ? "无限" : ai.dailyLimit}次', style: TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black54)),
              onTap: () {
                setState(() => _currentAiConfig = ai);
                _saveData();
                Navigator.pop(dialogContext);
              },
            );
          },
        );
      },
    );
  }

  Widget _buildCustomAiForm(BuildContext dialogContext) {
    final urlCtrl = TextEditingController(text: _currentAiConfig?.isBuiltIn == false ? _currentAiConfig!.apiUrl : '');
    final keyCtrl = TextEditingController(text: _currentAiConfig?.isBuiltIn == false ? _currentAiConfig!.apiKey : '');
    final modelCtrl = TextEditingController(text: _currentAiConfig?.isBuiltIn == false ? _currentAiConfig!.model : '');
    final textStyle = TextStyle(color: _isDarkMode ? Colors.white : Colors.black);
    final labelStyle = TextStyle(color: _isDarkMode ? Colors.white70 : Colors.black54);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          TextField(controller: urlCtrl, style: textStyle, decoration: InputDecoration(labelText: 'API 地址 (需带 /v1)', labelStyle: labelStyle)),
          TextField(controller: keyCtrl, style: textStyle, decoration: InputDecoration(labelText: 'API Key', labelStyle: labelStyle)),
          TextField(controller: modelCtrl, style: textStyle, decoration: InputDecoration(labelText: '模型名', labelStyle: labelStyle)),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () {
              if (urlCtrl.text.isEmpty || modelCtrl.text.isEmpty) return;
              setState(() {
                _currentAiConfig = AiConfig(
                  id: 'custom',
                  name: '自定义配置',
                  apiUrl: urlCtrl.text.trim(),
                  apiKey: keyCtrl.text.trim(),
                  model: modelCtrl.text.trim(),
                );
              });
              _saveData();
              Navigator.pop(dialogContext);
            },
            child: const Text('保存并使用'),
          )
        ],
      ),
    );
  }

  void _openCreateGroupChat() {
    List<String> selected = [];
    showDialog(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          backgroundColor: _isDarkMode ? const Color(0xFF222222) : Colors.white,
          title: Text('选择群成员', style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: _roles.length,
              itemBuilder: (c, i) => CheckboxListTile(
                title: Text(_roles[i].name, style: TextStyle(color: _isDarkMode ? Colors.white : Colors.black)),
                value: selected.contains(_roles[i].id),
                onChanged: (v) => setS(() {
                  v == true ? selected.add(_roles[i].id) : selected.remove(_roles[i].id);
                }),
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
            ElevatedButton(
              onPressed: selected.length < 2
                  ? null
                  : () {
                      setState(() {
                        _sessions.add(ChatSession(
                          id: DateTime.now().toString(),
                          title: '群聊(${selected.length}人)',
                          isGroup: true,
                          memberIds: selected,
                          messages: [],
                        ));
                        _currentSessionIndex = _sessions.length - 1;
                      });
                      _saveData();
                      Navigator.pop(c);
                    },
              child: const Text('创建'),
            )
          ],
        ),
      ),
    );
  }
}

// ================= 角色市场（官方 + 玩家分享） =================
class RoleStorePage extends StatefulWidget {
  final int initialTab;
  const RoleStorePage({super.key, this.initialTab = 0});
  @override
  State<RoleStorePage> createState() => _RoleStorePageState();
}

class _RoleStorePageState extends State<RoleStorePage> {
  late int _tabIndex;

  @override
  void initState() {
    super.initState();
    _tabIndex = widget.initialTab;
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: _tabIndex,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('☁️ 角色云端'),
          bottom: const TabBar(
            labelColor: Colors.lightBlueAccent,
            unselectedLabelColor: Colors.white70,
            indicatorColor: Colors.lightBlueAccent,
            tabs: [
              Tab(text: '官方市场'),
              Tab(text: '玩家分享库'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [
            _RoleListTab(
              listUrl: '$kApiBase/api/roles',
              roleBaseUrl: '$kApiBase/api/roles',
              isCommunity: false,
            ),
            _RoleListTab(
              listUrl: '$kUploadApiBase/api/community_roles',
              roleBaseUrl: '$kUploadApiBase/api/community_roles',
              isCommunity: true,
            ),
          ],
        ),
      ),
    );
  }
}

class _RoleListTab extends StatefulWidget {
  final String listUrl;
  final String roleBaseUrl;
  final bool isCommunity;
  const _RoleListTab({
    required this.listUrl,
    required this.roleBaseUrl,
    required this.isCommunity,
  });
  @override
  State<_RoleListTab> createState() => _RoleListTabState();
}

class _RoleListTabState extends State<_RoleListTab> {
  List<String> _allFiles = [];
  List<String> _filteredFiles = [];
  bool _isLoading = true;
  String _search = '';
  String _userId = '';

  @override
  void initState() {
    super.initState();
    _loadUserId();
    _fetchFiles();
  }

  Future<void> _loadUserId() async {
    final prefs = await SharedPreferences.getInstance();
    _userId = prefs.getString('userId') ?? '';
  }

  Future<void> _fetchFiles() async {
    setState(() => _isLoading = true);
    try {
      final res = await http.get(Uri.parse(widget.listUrl)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        List<dynamic> data = jsonDecode(utf8.decode(res.bodyBytes));
        setState(() {
          _allFiles = data.map((e) => (e is String ? e : e['name'].toString())).toList();
          _filteredFiles = _allFiles;
          _isLoading = false;
        });
      } else {
        setState(() => _isLoading = false);
      }
    } catch (e) {
      setState(() => _isLoading = false);
    }
  }

  void _filter(String val) {
    setState(() {
      _search = val.toLowerCase();
      _filteredFiles = _allFiles.where((f) => f.toLowerCase().contains(_search)).toList();
    });
  }

  Future<void> _downloadRole(String filename) async {
    try {
      final res = await http.get(Uri.parse('${widget.roleBaseUrl}/${Uri.encodeComponent(filename)}'));
      if (res.statusCode == 200) {
        Map<String, dynamic> json = jsonDecode(utf8.decode(res.bodyBytes));
        AiRole newRole = AiRole.fromJson(json);
        newRole.id = DateTime.now().millisecondsSinceEpoch.toString();
        final prefs = await SharedPreferences.getInstance();
        String? rStr = prefs.getString('roles_data');
        List<AiRole> roles = rStr != null ? (jsonDecode(rStr) as List).map((e) => AiRole.fromJson(e)).toList() : [];
        roles.add(newRole);
        await prefs.setString('roles_data', jsonEncode(roles.map((r) => r.toJson()).toList()));
        String? sStr = prefs.getString('sessions_data');
        List<ChatSession> sessions = sStr != null ? (jsonDecode(sStr) as List).map((e) => ChatSession.fromJson(e)).toList() : [];
        sessions.add(ChatSession(id: 'session_${newRole.id}', title: newRole.name, isGroup: false, memberIds: [newRole.id], messages: []));
        await prefs.setString('sessions_data', jsonEncode(sessions.map((s) => s.toJson()).toList()));
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('下载成功！返回角色页即可看到')));
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('下载失败: ${res.statusCode}')));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('下载失败: $e')));
      }
    }
  }

  Future<void> _deleteCommunityRole(String filename) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('删除分享角色'),
        content: Text('确定删除分享库里的「$filename」吗？只能删除自己上传的角色。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('取消')),
          ElevatedButton(onPressed: () => Navigator.pop(c, true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final res = await http.delete(
        Uri.parse('${widget.roleBaseUrl}/${Uri.encodeComponent(filename)}'),
        headers: {'X-User-Id': _userId},
      );
      if (res.statusCode == 200) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已删除')));
          _fetchFiles();
        }
      } else if (res.statusCode == 403) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('只能删除自己上传的角色')));
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败: ${res.statusCode}')));
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('删除失败: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  style: const TextStyle(color: Colors.white),
                  decoration: const InputDecoration(
                    hintText: '搜索角色名字...',
                    hintStyle: TextStyle(color: Colors.white60),
                    prefixIcon: Icon(Icons.search, color: Colors.white70),
                    filled: true,
                    fillColor: Color(0xFF2A2A2A),
                    border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(30))),
                  ),
                  onChanged: _filter,
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh, color: Colors.white70),
                onPressed: _fetchFiles,
              ),
            ],
          ),
        ),
        if (widget.isCommunity)
          const Padding(
            padding: EdgeInsets.only(left: 16, right: 16, bottom: 6),
            child: Text(
              '玩家上传的公开分享角色，管理员审核后可转官方；删除仅限自己上传的条目。',
              style: TextStyle(color: Colors.white60, fontSize: 12),
            ),
          ),
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _filteredFiles.isEmpty
                  ? const Center(child: Text('没有找到角色卡'))
                  : ListView.builder(
                      itemCount: _filteredFiles.length,
                      itemBuilder: (context, i) {
                        final file = _filteredFiles[i];
                        return ListTile(
                          title: Text(file.replaceAll('.json', '')),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.download, color: Colors.green),
                                onPressed: () => _downloadRole(file),
                              ),
                              if (widget.isCommunity)
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                  onPressed: () => _deleteCommunityRole(file),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
        ),
      ],
    );
  }
}

// ================= 聊天核心页面 =================
class ChatView extends StatefulWidget {
  final ChatSession session;
  final List<AiRole> roles;
  final AiConfig? aiConfig;
  final String userId;
  final bool isDarkMode;
  final bool isLiquidGlass;
  final bool isFakeThinking;
  final int? fakeThinkingLimit;
  final Future<void> Function() onSave;
  final ValueChanged<String> onExprChanged;

  const ChatView({
    super.key,
    required this.session,
    required this.roles,
    this.aiConfig,
    required this.userId,
    required this.isDarkMode,
    required this.isLiquidGlass,
    required this.isFakeThinking,
    required this.fakeThinkingLimit,
    required this.onSave,
    required this.onExprChanged,
  });

  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _imagePicker = ImagePicker();
  bool _isLoading = false;
  String? _pendingImageData;

  @override
  void initState() {
    super.initState();
    _scrollToBottom();
  }

  @override
  void dispose() {
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _pickImage() async {
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 1024,
        maxHeight: 1024,
        imageQuality: 70,
      );
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      String mime = 'image/jpeg';
      final lower = picked.name.toLowerCase();
      if (lower.endsWith('.png')) {
        mime = 'image/png';
      } else if (lower.endsWith('.webp')) {
        mime = 'image/webp';
      } else if (lower.endsWith('.gif')) {
        mime = 'image/gif';
      }
      final dataUri = 'data:$mime;base64,${base64Encode(bytes)}';
      if (dataUri.length > 1500000) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('图片过大，请换一张小一点的图片')));
        }
        return;
      }
      setState(() => _pendingImageData = dataUri);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('选择图片失败: $e')));
      }
    }
  }

  Widget _buildDataImage(String dataUri, {double? width, double? height}) {
    try {
      return Image.memory(
        base64Decode(dataUri.split(',').last),
        width: width,
        height: height,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => const Icon(Icons.broken_image, color: Colors.grey),
      );
    } catch (_) {
      return const Icon(Icons.broken_image, color: Colors.grey);
    }
  }

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    final img = _pendingImageData;
    if (text.isEmpty && img == null) return;
    if (widget.aiConfig == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('请先在 设置 -> AI配置 中选择引擎')));
      return;
    }
    ChatMessage userMsg = ChatMessage(role: 'user', content: text, imageData: img, time: _getTime());
    setState(() {
      widget.session.messages.add(userMsg);
      _controller.clear();
      _pendingImageData = null;
      _isLoading = true;
    });
    await widget.onSave();
    _scrollToBottom();
    List<AiRole> members = widget.roles.where((r) => widget.session.memberIds.contains(r.id)).toList();
    if (members.isEmpty) {
      if (mounted) setState(() => _isLoading = false);
      return;
    }
    try {
      if (widget.session.isGroup) {
        for (var m in members) {
          await _fetchReply(m, true);
        }
      } else {
        await _fetchReply(members.first, false);
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
      await widget.onSave();
    }
  }

  void _addNormalizedMsg(List<Map<String, dynamic>> out, String role, dynamic content) {
    if (content is String && content.trim().isEmpty) return;
    if (content is List && content.isEmpty) return;
    if (out.isNotEmpty && out.last['role'] == role) {
      final prev = out.last['content'];
      if (prev is String && content is String) {
        out.last['content'] = '${prev.trim()}\n${content.trim()}';
        return;
      }
      if (prev is String && content is List) {
        final list = List<Map<String, dynamic>>.from(content.map((e) => Map<String, dynamic>.from(e as Map)));
        for (final part in list) {
          if (part['type'] == 'text') {
            part['text'] = '${prev.trim()}\n${(part['text'] ?? '').toString()}'.trim();
            break;
          }
        }
        out.last['content'] = list;
        return;
      }
      if (prev is List && content is String) {
        final list = List<Map<String, dynamic>>.from(prev.map((e) => Map<String, dynamic>.from(e as Map)));
        bool merged = false;
        for (final part in list) {
          if (part['type'] == 'text') {
            part['text'] = '${(part['text'] ?? '').toString()}\n${content.trim()}'.trim();
            merged = true;
            break;
          }
        }
        if (!merged) list.insert(0, {'type': 'text', 'text': content.trim()});
        out.last['content'] = list;
        return;
      }
    }
    out.add({'role': role, 'content': content});
  }

  Future<void> _fetchReply(AiRole role, bool isGroup) async {
    String sys = '';
    if (role.worldView.isNotEmpty) sys += '【当前世界观背景设定】\n${role.worldView}\n\n';
    sys += '【你的角色设定】\n${role.systemPrompt}';
    if (role.memory.isNotEmpty) sys += '\n\n【长期记忆】\n${role.memory}\n';
    sys += '\n【记忆更新指令】在回复末尾用 <memory> </memory> 输出更新后的完整记忆（不超过100字）。\n';
    if (widget.isFakeThinking) sys += '\n格式要求：1.先用 <think> </think> 输出内心戏；2.再输出正文；3.最后带[表情:xxx]。\n';

    final List<Map<String, dynamic>> msgs = [];
    _addNormalizedMsg(msgs, 'system', sys);

    final hist = widget.session.messages;
    final int lastIndex = hist.length - 1;

    for (int i = 0; i < hist.length; i++) {
      final m = hist[i];
      if (m.role == 'user') {
        final hasImg = m.imageData != null && m.imageData!.isNotEmpty;
        if (hasImg) {
          if (i == lastIndex) {
            final parts = <Map<String, dynamic>>[];
            parts.add({'type': 'text', 'text': m.content.isEmpty ? '请看这张图片' : m.content});
            parts.add({
              'type': 'image_url',
              'image_url': {'url': m.imageData!},
            });
            _addNormalizedMsg(msgs, 'user', parts);
          } else {
            final text = m.content.isEmpty ? '请回答我的问题' : m.content;
            _addNormalizedMsg(msgs, 'user', '$text\n[历史图片已省略]');
          }
        } else {
          if (m.content.trim().isNotEmpty) {
            _addNormalizedMsg(msgs, 'user', m.content);
          }
        }
      } else {
        if (m.content.trim().isEmpty || m.content.trim().startsWith('❌')) continue;
        if (isGroup && m.senderName != role.name) {
          _addNormalizedMsg(msgs, 'user', '[队友 ${m.senderName} 发言] ${m.content}');
        } else {
          String assistantMsg = m.content;
          if (widget.isFakeThinking && m.thinking != null && m.thinking!.trim().isNotEmpty) {
            assistantMsg = '<think>${m.thinking}</think>\n$assistantMsg';
          }
          _addNormalizedMsg(msgs, 'assistant', assistantMsg);
        }
      }
    }

    int maxRetries = 5;
    http.Response? res;
    for (int attempt = 1; attempt <= maxRetries; attempt++) {
      try {
        if (widget.aiConfig!.isBuiltIn) {
          res = await http.post(
            Uri.parse('$kApiBase/api/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'userId': widget.userId,
              'aiId': widget.aiConfig!.id,
              'messages': msgs,
            }),
          ).timeout(const Duration(seconds: 60));
        } else {
          final String cleanUrl = '${widget.aiConfig!.apiUrl.trim().replaceAll(RegExp(r'/+$'), '')}/chat/completions';
          res = await http.post(
            Uri.parse(cleanUrl),
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer ${widget.aiConfig!.apiKey.trim()}',
            },
            body: jsonEncode({
              'model': widget.aiConfig!.model.trim(),
              'messages': msgs,
              'temperature': 0.9,
            }),
          ).timeout(const Duration(seconds: 60));
        }
        if (res.statusCode == 200) break;
        if (res.statusCode == 429 || res.statusCode >= 500) {
          if (attempt < maxRetries) await Future.delayed(const Duration(seconds: 2));
          continue;
        }
        break;
      } catch (e) {
        if (attempt < maxRetries) await Future.delayed(const Duration(seconds: 2));
      }
    }

    try {
      if (res == null) throw Exception('网络异常，请检查连接');
      if (res.statusCode == 429) throw Exception('今日全服次数已用完或接口限流，请重试');
      if (res.statusCode == 403) throw Exception('请求失败: 403（Key无权限或接口地区限制）');
      if (res.statusCode != 200) throw Exception('请求失败: ${res.statusCode}');
      final dynamic msgContent = jsonDecode(utf8.decode(res.bodyBytes))['choices'][0]['message']['content'];
      String raw = msgContent is String ? msgContent : jsonEncode(msgContent);
      String reply = raw;
      String? think;
      final memM = RegExp(r'<memory>([\s\S]*?)</memory>').firstMatch(reply);
      if (memM != null) {
        role.memory = memM.group(1)!.trim();
        reply = reply.replaceAll(memM.group(0)!, '');
      }
      if (widget.isFakeThinking) {
        final thinkM = RegExp(r'<think>([\s\S]*?)</think>').firstMatch(reply);
        if (thinkM != null) {
          think = thinkM.group(1)!.trim();
          reply = reply.replaceAll(thinkM.group(0)!, '').trim();
        }
      }
      final expM = RegExp(r'[\[【（(]\s*表情\s*[:：]\s*([^\]】）)]+?)\s*[\]】）)]').firstMatch(reply);
      if (expM != null) {
        widget.onExprChanged(expM.group(1)!.trim());
        reply = reply.replaceAll(expM.group(0)!, '');
      }
      if (reply.trim().isEmpty) reply = '（无正文）';
      widget.session.messages.add(ChatMessage(
        role: 'assistant',
        content: reply.trim(),
        senderName: role.name,
        thinking: think,
        time: _getTime(),
      ));
      if (mounted) {
        setState(() {});
        _scrollToBottom();
      }
    } catch (e) {
      widget.session.messages.add(ChatMessage(
        role: 'assistant',
        content: '❌ $e',
        senderName: role.name,
        time: _getTime(),
      ));
      if (mounted) setState(() {});
    }
  }

  String _getTime() {
    var n = DateTime.now();
    return '${n.hour.toString().padLeft(2, '0')}:${n.minute.toString().padLeft(2, '0')}';
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _showMessageMenu(ChatMessage m, int index) async {
    final isUser = m.role == 'user';
    showModalBottomSheet(
      context: context,
      backgroundColor: widget.isDarkMode ? const Color(0xFF222222) : Colors.white,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.copy, color: widget.isDarkMode ? Colors.white70 : Colors.black87),
              title: Text('复制', style: TextStyle(color: widget.isDarkMode ? Colors.white : Colors.black)),
              onTap: () {
                Clipboard.setData(ClipboardData(text: m.content));
                Navigator.pop(c);
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('已复制')));
              },
            ),
            if (!isUser)
              ListTile(
                leading: Icon(Icons.edit_outlined, color: widget.isDarkMode ? Colors.white70 : Colors.black87),
                title: Text('修改 AI 消息', style: TextStyle(color: widget.isDarkMode ? Colors.white : Colors.black)),
                onTap: () {
                  Navigator.pop(c);
                  _editAiMessage(m);
                },
              ),
            ListTile(
              leading: const Icon(Icons.undo, color: Colors.redAccent),
              title: const Text('撤回 / 删除', style: TextStyle(color: Colors.redAccent)),
              onTap: () {
                Navigator.pop(c);
                _recallMessage(index);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _recallMessage(int index) {
    if (index < 0 || index >= widget.session.messages.length) return;
    setState(() {
      widget.session.messages.removeAt(index);
    });
    widget.onSave();
  }

  void _editAiMessage(ChatMessage m) {
    final ctrl = TextEditingController(text: m.content);
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: widget.isDarkMode ? const Color(0xFF222222) : Colors.white,
        title: Text('修改 AI 消息', style: TextStyle(color: widget.isDarkMode ? Colors.white : Colors.black)),
        content: TextField(
          controller: ctrl,
          maxLines: 6,
          style: TextStyle(color: widget.isDarkMode ? Colors.white : Colors.black),
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('取消')),
          ElevatedButton(
            onPressed: () {
              setState(() {
                m.content = ctrl.text.trim();
              });
              widget.onSave();
              Navigator.pop(c);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inputBar = Container(
      color: widget.isLiquidGlass
          ? Colors.transparent
          : (widget.isDarkMode ? Colors.black.withOpacity(0.3) : Colors.white.withOpacity(0.8)),
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.image_outlined, color: widget.isDarkMode ? Colors.lightBlueAccent : Colors.blueAccent),
            onPressed: _isLoading ? null : _pickImage,
          ),
          Expanded(
            child: TextField(
              controller: _controller,
              style: TextStyle(color: widget.isDarkMode ? Colors.white : Colors.black),
              decoration: InputDecoration(
                hintText: '输入消息...',
                hintStyle: TextStyle(color: widget.isDarkMode ? Colors.white54 : Colors.black45),
                border: InputBorder.none,
              ),
            ),
          ),
          IconButton(
            icon: _isLoading
                ? const CircularProgressIndicator(strokeWidth: 2)
                : Icon(Icons.send, color: widget.isDarkMode ? Colors.lightBlueAccent : Colors.blueAccent),
            onPressed: _isLoading ? null : _sendMessage,
          )
        ],
      ),
    );

    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scrollController,
            padding: const EdgeInsets.all(10),
            itemCount: widget.session.messages.length,
            itemBuilder: (context, index) {
              final m = widget.session.messages[index];
              final isUser = m.role == 'user';
              return GestureDetector(
                onLongPress: () => _showMessageMenu(m, index),
                child: Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 5),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isUser
                          ? Colors.blueAccent
                          : (widget.isDarkMode ? const Color(0xFF2A2A2A).withOpacity(0.9) : Colors.grey.shade200),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!isUser && widget.session.isGroup)
                          Text(m.senderName ?? '', style: const TextStyle(color: Colors.orange, fontSize: 12)),
                        if (m.imageData != null && m.imageData!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: _buildDataImage(m.imageData!, width: 180),
                            ),
                          ),
                        if (m.thinking != null)
                          ExpansionTile(
                            initiallyExpanded: false,
                            tilePadding: EdgeInsets.zero,
                            title: Text(
                              '💭 伪深度思考',
                              style: TextStyle(fontSize: 12, color: widget.isDarkMode ? Colors.white70 : Colors.black54),
                            ),
                            children: [
                              Text(
                                m.thinking!,
                                style: TextStyle(color: widget.isDarkMode ? Colors.white70 : Colors.black54),
                              )
                            ],
                          ),
                        if (m.content.isNotEmpty)
                          Text(
                            m.content,
                            style: TextStyle(
                              fontSize: 16,
                              color: isUser ? Colors.white : (widget.isDarkMode ? Colors.white : Colors.black),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (_pendingImageData != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            color: Colors.black.withOpacity(0.5),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: _buildDataImage(_pendingImageData!, width: 56, height: 56),
                ),
                const SizedBox(width: 8),
                const Expanded(child: Text('已选择图片，等待发送', style: TextStyle(color: Colors.white70, fontSize: 12))),
                IconButton(
                  icon: const Icon(Icons.close, color: Colors.white70, size: 18),
                  onPressed: () => setState(() => _pendingImageData = null),
                ),
              ],
            ),
          ),
        ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: widget.isLiquidGlass ? 18 : 10, sigmaY: widget.isLiquidGlass ? 18 : 10),
            child: inputBar,
          ),
        ),
      ],
    );
  }
}
