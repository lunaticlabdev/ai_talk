import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';

final storage = FlutterSecureStorage();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: ".env");
  runApp(const MyApp());
}

// ======================
class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  String? token;

  @override
  void initState() {
    super.initState();
    checkLogin();
  }

  Future<void> checkLogin() async {
    final t = await storage.read(key: "token");
    setState(() => token = t);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: token == null
          ? const LoginPage()
          : ChatPage(token: token!),
    );
  }
}

// ======================
// 🔐 Login
// ======================
class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final idController = TextEditingController();
  final passController = TextEditingController();

  bool loading = false;
  String? error;

  late final String apiBase;

  @override
  void initState() {
    super.initState();
    apiBase = dotenv.env['API_BASE'] ?? "";
  }

  Future<void> login() async {
    setState(() {
      loading = true;
      error = null;
    });

    try {
      final res = await http.post(
        Uri.parse(apiBase),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "action": "login",
          "id": idController.text.trim(),
          "password": passController.text.trim(),
        }),
      );

      if (res.statusCode == 200) {
        final token = jsonDecode(res.body)["token"];
        await storage.write(key: "token", value: token);

        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => ChatPage(token: token),
          ),
        );
      } else {
        setState(() => error = res.body);
      }
    } catch (e) {
      setState(() => error = "通信エラー: $e");
    }

    setState(() => loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const SizedBox(height: 80),
                  const Text("ログイン", style: TextStyle(fontSize: 24)),
                  const SizedBox(height: 40),
                  TextField(
                    controller: idController,
                    decoration: const InputDecoration(labelText: "ID"),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: passController,
                    obscureText: true,
                    decoration:
                    const InputDecoration(labelText: "Password"),
                  ),
                  const SizedBox(height: 24),
                  ElevatedButton(
                    onPressed: loading ? null : login,
                    child: loading
                        ? const CircularProgressIndicator()
                        : const Text("ログイン"),
                  ),
                  if (error != null)
                    Text(error!,
                        style: const TextStyle(color: Colors.red)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ======================
// 💬 Chat
// ======================
class ChatPage extends StatefulWidget {
  final String token;
  const ChatPage({super.key, required this.token});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _controller = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  final List<Message> _messages = [];

  bool _isLoading = false;
  bool _isListening = false;

  String _speechText = "";

  late final String apiBase;
  late stt.SpeechToText _speech;
  late FlutterTts _tts;

  @override
  void initState() {
    super.initState();
    apiBase = dotenv.env['API_BASE'] ?? "";
    _speech = stt.SpeechToText();
    _tts = FlutterTts();

    _tts.setLanguage("ja-JP");
    _tts.setSpeechRate(0.5);
    _tts.setVolume(1.0);
    _tts.setPitch(1.0);
    _tts.awaitSpeakCompletion(true);

    // ★ iOS最重要：再生モードに固定
    _tts.setIosAudioCategory(
      IosTextToSpeechAudioCategory.playback,
      [
        IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
        IosTextToSpeechAudioCategoryOptions.allowBluetooth,
      ],
      IosTextToSpeechAudioMode.defaultMode,
    );
  }

  // ======================
  Future<void> sendMessage({
    String? text,
    bool isVoice = false,
  }) async {
    final message = text ?? _controller.text.trim();
    if (message.isEmpty) return;

    setState(() {
      _messages.add(Message(text: message, isUser: true));
      _isLoading = true;
    });

    if (text == null) _controller.clear();

    try {
      final res = await http.post(
        Uri.parse(apiBase),
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer ${widget.token}",
        },
        body: jsonEncode({
          "action": "chat",
          "text": message,
        }),
      );

      if (res.statusCode == 401) {
        await handleLogout();
        return;
      }

      final reply = jsonDecode(res.body)["reply"] ?? "エラー";

      setState(() {
        _messages.add(Message(text: reply, isUser: false));
      });

      if (isVoice) {
        await _tts.stop();

        // ★ 念のため毎回再設定（iOS安定化）
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [
            IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
            IosTextToSpeechAudioCategoryOptions.allowBluetooth,
          ],
          IosTextToSpeechAudioMode.defaultMode,
        );

        await Future.delayed(const Duration(milliseconds: 200));
        await _tts.speak(reply);
      }

    } catch (e) {
      setState(() {
        _messages.add(Message(text: "通信エラー: $e", isUser: false));
      });
    }

    setState(() => _isLoading = false);
    scrollToBottom();
  }

  // ======================
  Future<void> toggleListening() async {
    if (!_isListening) {
      final ok = await _speech.initialize();
      if (ok) {
        setState(() => _isListening = true);

        _speech.listen(
          localeId: "ja_JP",
          onResult: (r) {
            _speechText = r.recognizedWords;
          },
        );
      }
    } else {
      await _speech.stop();
      await _speech.cancel(); // ★ 完全終了

      setState(() => _isListening = false);

      if (_speechText.trim().isNotEmpty) {
        final text = _speechText;
        _speechText = "";

        await Future.delayed(const Duration(milliseconds: 500));
        sendMessage(text: text, isVoice: true);
      }
    }
  }

  void scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(
          _scrollController.position.maxScrollExtent,
        );
      }
    });
  }

  Future<void> handleLogout() async {
    await storage.delete(key: "token");

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
          (_) => false,
    );
  }

  Future<void> logout() async {
    await handleLogout();
  }

  // ======================
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text("AIチャット"),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: logout,
          )
        ],
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: ListView.builder(
                controller: _scrollController,
                padding:
                const EdgeInsets.only(bottom: 100, top: 8),
                itemCount: _messages.length,
                itemBuilder: (_, i) {
                  final m = _messages[i];
                  return Align(
                    alignment: m.isUser
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      margin: const EdgeInsets.symmetric(
                          vertical: 4, horizontal: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: m.isUser
                            ? Colors.blue[200]
                            : Colors.grey[300],
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(m.text),
                    ),
                  );
                },
              ),
            ),

            if (_isListening)
              Positioned(
                bottom: 110,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.red[200],
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text("🎤 録音中..."),
                  ),
                ),
              ),

            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        enabled: !_isListening,
                        decoration: InputDecoration(
                          hintText: _isListening
                              ? "録音中..."
                              : "メッセージ",
                          border: const OutlineInputBorder(),
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.send),
                      onPressed:
                      _isListening ? null : () => sendMessage(),
                    ),
                    IconButton(
                      icon: Icon(
                        _isListening
                            ? Icons.mic
                            : Icons.mic_none,
                        color: _isListening
                            ? Colors.red
                            : Colors.black,
                      ),
                      onPressed: toggleListening,
                    ),
                  ],
                ),
              ),
            ),

            if (_isLoading)
              const Center(child: CircularProgressIndicator()),
          ],
        ),
      ),
    );
  }
}

// ======================
class Message {
  final String text;
  final bool isUser;

  Message({required this.text, required this.isUser});
}
