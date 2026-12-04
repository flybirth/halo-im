import 'dart:async';

import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/api_error.dart';
import '../core/saved_login.dart';
import '../theme.dart';

enum AuthMode { login, register, reset }

class AuthPage extends StatefulWidget {
  const AuthPage({super.key, required this.app});
  final AppController app;
  @override
  State<AuthPage> createState() => _AuthPageState();
}

class _AuthPageState extends State<AuthPage> {
  final _form = GlobalKey<FormState>();
  final _account = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _name = TextEditingController();
  final _code = TextEditingController();
  final _invite = TextEditingController();
  AuthMode _mode = AuthMode.login;
  bool _hidePassword = true;
  bool _sendingCode = false;
  bool _resetting = false;
  bool _remember = true;
  bool _rememberTouched = false;
  int _seconds = 0;
  String? _error;
  String? _notice;
  ({String account, String password})? _saved;
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    unawaited(_loadSavedLogin());
  }

  Future<void> _loadSavedLogin() async {
    final saved = await SavedLogin(widget.app.vault.store).read();
    if (!mounted || saved == null) return;
    setState(() {
      _saved = saved;
      if (_account.text.isEmpty) _account.text = saved.account;
      if (_password.text.isEmpty && _mode == AuthMode.login) {
        _password.text = saved.password;
      }
      if (!_rememberTouched) _remember = true;
    });
  }

  void _restoreRememberedPassword() {
    final saved = _saved;
    if (!_remember || saved == null || _mode != AuthMode.login) return;
    if (_account.text.trim().isEmpty) _account.text = saved.account;
    if (_password.text.isEmpty && _account.text.trim() == saved.account) {
      _password.text = saved.password;
    }
  }
  String get _title => switch (_mode) {
    AuthMode.login => '欢迎回来',
    AuthMode.register => '创建账号',
    AuthMode.reset => '重置密码',
  };
  bool get _busy => widget.app.busy || _resetting;
  // A code request belongs to this exact form and email. Keep them stable
  // until it completes instead of applying a late result to another mode.
  bool get _locked => _busy || _sendingCode;
  @override
  void dispose() {
    for (final field in [
      _account,
      _password,
      _confirmation,
      _name,
      _code,
      _invite,
    ]) {
      field.dispose();
    }
    _timer?.cancel();
    super.dispose();
  }

  void _switch(AuthMode mode) {
    final account = _account.text;
    final name = _name.text;
    setState(() {
      _mode = mode;
      _error = null;
      _notice = null;
      _password.clear();
      _confirmation.clear();
      _code.clear();
    });
    _form.currentState?.reset();
    _account.text = account;
    _name.text = name;
    if (mode == AuthMode.login) _restoreRememberedPassword();
    if (mounted) setState(() {});
  }

  Future<void> _sendCode() async {
    if (_locked || _seconds > 0) return;
    final email = _account.text.trim().toLowerCase();
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      setState(() => _error = '请输入有效邮箱');
      return;
    }
    setState(() {
      _sendingCode = true;
      _error = null;
      _notice = '正在向「$email」发送验证码…';
    });
    try {
      final delivery = await widget.app.api.request(
        'POST',
        '/front/api/password/send_code',
        {'email': email},
        authenticated: false,
      );
      if (delivery is Map && delivery['delivery_configured'] == false) {
        throw const ApiError('暂时无法发送验证码，请稍后重试');
      }
      if (!mounted) return;
      setState(() => _seconds = 60);
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted || _seconds <= 1) {
          timer.cancel();
        }
        if (mounted) setState(() => _seconds = (_seconds - 1).clamp(0, 60));
      });
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = '「$email」验证码发送失败：${friendlyError(error)}',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _sendingCode = false;
          _notice = null;
        });
      }
    }
  }

  Future<void> _submit() async {
    if (_locked || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    if (_mode == AuthMode.reset) {
      final email = _account.text.trim().toLowerCase();
      final nextPassword = _password.text;
      setState(() {
        _resetting = true;
        _error = null;
        _notice = '正在重置「$email」的密码…';
      });
      try {
        await widget.app.api.request('POST', '/front/api/password/reset', {
          'email': email,
          'code': _code.text.trim(),
          'new_password': nextPassword,
        }, authenticated: false);
        if (!mounted) return;
        try {
          final saved = SavedLogin(widget.app.vault.store);
          if (_remember) {
            await saved.write(email, nextPassword);
            _saved = (account: email, password: nextPassword);
          } else {
            await saved.clear();
            _saved = null;
          }
        } catch (_) {
          // The password was already changed. Filling the form next time is optional.
        }
        if (!mounted) return;
        _switch(AuthMode.login);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('密码已更新，请重新登录')));
      } catch (error) {
        if (mounted) {
          setState(() => _error = '「$email」重置失败：${friendlyError(error)}');
        }
      } finally {
        if (mounted) {
          setState(() {
            _resetting = false;
            _notice = null;
          });
        }
      }
      return;
    }
    setState(() => _error = null);
    await widget.app.authenticate(
      _mode == AuthMode.login
          ? {'account': _account.text.trim(), 'password': _password.text}
          : {
              'username': _account.text.trim(),
              'nickname': _name.text.trim(),
              'password': _password.text,
              'invitation_code': _invite.text.trim(),
            },
      register: _mode == AuthMode.register,
      remember: _remember,
    );
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    bool password = false,
    IconData? icon,
    Iterable<String>? autofillHints,
    bool submit = false,
    TextInputType? keyboard,
    String? Function(String?)? validator,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: TextFormField(
      controller: controller,
      enabled: !_locked,
      obscureText: password && _hidePassword,
      keyboardType: keyboard,
      textInputAction: submit ? TextInputAction.done : TextInputAction.next,
      autofillHints: autofillHints,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      // Credentials and verification codes must not be silently rewritten by
      // an IME. Only the human-readable display name benefits from suggestions.
      autocorrect: identical(controller, _name),
      enableSuggestions: identical(controller, _name),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        suffixIcon: password
            ? IconButton(
                tooltip: '显示或隐藏密码',
                onPressed: _locked
                    ? null
                    : () => setState(() => _hidePassword = !_hidePassword),
                icon: Icon(
                  _hidePassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              )
            : null,
      ),
      validator:
          validator ??
          (value) => value == null || value.trim().isEmpty ? '请填写$label' : null,
      // The next keyboard action already advances focus; do not advance twice.
      onFieldSubmitted: submit ? (_) => _submit() : null,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final login = _mode == AuthMode.login;
    final compact =
        MediaQuery.sizeOf(context).height < 700 ||
        MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope(
      canPop: login,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_locked) _switch(AuthMode.login);
      },
      child: Scaffold(
        backgroundColor: Colors.white,
        body: SafeArea(
          child: GestureDetector(
            onTap: () => FocusScope.of(context).unfocus(),
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: AutofillGroup(
                      child: Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              children: [
                                if (!login)
                                  IconButton(
                                    tooltip: '返回登录',
                                    onPressed: _locked
                                        ? null
                                        : () => _switch(AuthMode.login),
                                    icon: const Icon(Icons.arrow_back_rounded),
                                  ),
                                Image.asset(
                                  'assets/brand/halo-logo.png',
                                  width: 112,
                                  height: 38,
                                  fit: BoxFit.contain,
                                ),
                              ],
                            ),
                            SizedBox(height: compact ? 32 : 56),
                            if (login) ...[
                              const _ConnectionMark(),
                              const SizedBox(height: 24),
                            ],
                            Text(
                              _title,
                              style: Theme.of(context).textTheme.headlineLarge,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              switch (_mode) {
                                AuthMode.login => '与重要的人，保持连接。',
                                AuthMode.register => '填写账号、昵称和 6 位邀请码。',
                                AuthMode.reset => '通过注册邮箱验证，重新设置密码。',
                              },
                              style: const TextStyle(
                                color: LinkxTheme.muted,
                                fontSize: 14,
                              ),
                            ),
                            const SizedBox(height: 30),
                            _field(
                              _account,
                              login || _mode == AuthMode.register ? '账号' : '邮箱',
                              icon: login || _mode == AuthMode.register
                                  ? Icons.person_outline_rounded
                                  : Icons.alternate_email_rounded,
                              keyboard: _mode == AuthMode.reset
                                  ? TextInputType.emailAddress
                                  : TextInputType.text,
                              autofillHints: login || _mode == AuthMode.register
                                  ? const [AutofillHints.username]
                                  : const [AutofillHints.email],
                              validator: (value) => (value ?? '').trim().isEmpty
                                  ? (_mode == AuthMode.reset
                                        ? '请输入邮箱'
                                        : '请输入账号')
                                  : _mode == AuthMode.reset &&
                                        !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
                                            .hasMatch(value!.trim())
                                  ? '邮箱格式不正确'
                                  : null,
                            ),
                            if (_mode == AuthMode.reset) ...[
                              _field(
                                _code,
                                '邮箱验证码',
                                icon: Icons.mark_email_read_outlined,
                                keyboard: TextInputType.number,
                                autofillHints: const [
                                  AutofillHints.oneTimeCode,
                                ],
                                validator: (value) =>
                                    RegExp(r'^\d{6}$')
                                        .hasMatch((value ?? '').trim())
                                    ? null
                                    : '请输入六位验证码',
                              ),
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  onPressed:
                                      _sendingCode || _seconds > 0 || _busy
                                      ? null
                                      : _sendCode,
                                  child: Text(
                                    _seconds > 0
                                        ? '$_seconds 秒后可重发'
                                        : _sendingCode
                                        ? '发送中'
                                        : '获取验证码',
                                  ),
                                ),
                              ),
                            ],
                            if (_mode == AuthMode.register)
                              _field(
                                _name,
                                '昵称',
                                icon: Icons.badge_outlined,
                                autofillHints: const [AutofillHints.nickname],
                              ),
                            _field(
                              _password,
                              '密码',
                              password: true,
                              icon: Icons.lock_outline_rounded,
                              submit: login,
                              autofillHints: login
                                  ? const [AutofillHints.password]
                                  : const [AutofillHints.newPassword],
                              validator: (value) => (value ?? '').isEmpty
                                  ? '请输入密码'
                                  : !login && value!.length < 6
                                  ? '密码至少六位'
                                  : null,
                            ),
                            if (login)
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                alignment: WrapAlignment.spaceBetween,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Checkbox(
                                        value: _remember,
                                        visualDensity: VisualDensity.compact,
                                        materialTapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        onChanged: _locked
                                            ? null
                                            : (value) {
                                                _rememberTouched = true;
                                                setState(
                                                  () => _remember =
                                                      value ?? false,
                                                );
                                              },
                                      ),
                                      GestureDetector(
                                        onTap: _locked
                                            ? null
                                            : () {
                                                _rememberTouched = true;
                                                setState(
                                                  () => _remember = !_remember,
                                                );
                                              },
                                        child: const Text(
                                          '记住账号密码',
                                          style: TextStyle(fontSize: 14),
                                        ),
                                      ),
                                    ],
                                  ),
                                  TextButton(
                                    onPressed: _locked
                                        ? null
                                        : () => _switch(AuthMode.reset),
                                    child: const Text('忘记密码'),
                                  ),
                                ],
                              ),
                            if (!login)
                              _field(
                                _confirmation,
                                '确认密码',
                                password: true,
                                icon: Icons.lock_outline_rounded,
                                submit: _mode == AuthMode.reset,
                                validator: (value) =>
                                    value == _password.text ? null : '两次密码不一致',
                              ),
                            if (_mode == AuthMode.register)
                              _field(
                                _invite,
                                '邀请码',
                                icon: Icons.confirmation_number_outlined,
                                keyboard: TextInputType.number,
                                submit: true,
                                validator: (value) =>
                                    RegExp(r'^\d{6}$')
                                        .hasMatch((value ?? '').trim())
                                    ? null
                                    : '请输入6位邀请码',
                              ),
                            if ((_notice ?? widget.app.activity) != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Text(
                                  _notice ?? widget.app.activity!,
                                  style: const TextStyle(
                                    color: LinkxTheme.muted,
                                    fontSize: 13,
                                    height: 1.4,
                                  ),
                                ),
                              ),
                            if (_error != null || widget.app.error != null)
                              Container(
                                margin: const EdgeInsets.only(bottom: 16),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF2F0),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  _error ?? widget.app.error!,
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            const SizedBox(height: 8),
                            FilledButton(
                              onPressed: _locked ? null : _submit,
                              style: FilledButton.styleFrom(
                                minimumSize: const Size.fromHeight(56),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                textStyle: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              child: _busy
                                    ? const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : Text(switch (_mode) {
                                        AuthMode.login => '登录',
                                        AuthMode.register => '注册',
                                        AuthMode.reset => '保存新密码',
                                      }),
                            ),
                            const SizedBox(height: 18),
                            Wrap(
                              alignment: WrapAlignment.center,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                if (login)
                                  const Text(
                                    '还没有账号？',
                                    style: TextStyle(
                                      color: LinkxTheme.muted,
                                      fontSize: 13,
                                    ),
                                  ),
                                TextButton(
                                  onPressed: _locked
                                      ? null
                                      : () => _switch(
                                          login
                                              ? AuthMode.register
                                              : AuthMode.login,
                                        ),
                                  child: Text(login ? '注册账号' : '返回登录'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 28),
                            const Text(
                              'Halo · 连接，让生活更近',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: LinkxTheme.muted,
                                fontSize: 11,
                                letterSpacing: 0.4,
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Lightweight, local UI geometry; no network image or decorative animation.
class _ConnectionMark extends StatelessWidget {
  const _ConnectionMark();
  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: Container(
      width: 72,
      height: 72,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: LinkxTheme.blue,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 46,
            height: 28,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.all(Radius.circular(12)),
            ),
            child: const Text(
              'Halo',
              style: TextStyle(
                color: LinkxTheme.blue,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                height: 1,
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: CustomPaint(
                size: const Size(10, 7),
                painter: _HaloTailPainter(),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _HaloTailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFFFFFFFF);
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width * .15, size.height)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
