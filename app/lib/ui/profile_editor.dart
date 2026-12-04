import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../app_controller.dart';
import '../core/business_api.dart';
import '../im/social_service.dart';
import 'shared.dart';

class ProfileEditor extends StatefulWidget {
  const ProfileEditor({super.key, required this.app, required this.profile});
  final AppController app;
  final Json profile;
  @override
  State<ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<ProfileEditor> {
  final form = GlobalKey<FormState>();
  late final nickname = TextEditingController(
    text: '${widget.profile['nickname'] ?? ''}',
  );
  late final signature = TextEditingController(
    text: '${widget.profile['signature'] ?? ''}',
  );
  late int gender = intValue(widget.profile['gender']).clamp(0, 2);
  late String birthday = '${widget.profile['birthday'] ?? ''}';
  String? avatarFile, uploadedAvatar, error;
  bool busy = false;
  late final String owner;
  late final int ownerGeneration;
  bool get ownsPage =>
      mounted &&
      owner.isNotEmpty &&
      widget.app.vault.generation == ownerGeneration &&
      widget.app.vault.session?.userId == owner;
  @override
  void initState() {
    super.initState();
    owner = widget.app.vault.session?.userId ?? '';
    ownerGeneration = widget.app.vault.generation;
  }

  @override
  void dispose() {
    nickname.dispose();
    signature.dispose();
    super.dispose();
  }

  Future<void> pickAvatar() async {
    if (!ownsPage || busy) return;
    setState(() => busy = true);
    await runAction(context, () async {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 88,
      );
      if (photo != null && ownsPage) setState(() => avatarFile = photo.path);
    });
    if (ownsPage) setState(() => busy = false);
  }

  Future<void> save() async {
    if (!ownsPage || busy || form.currentState?.validate() != true) return;
    // Capture user input before any native/network await; disposed controllers
    // or a replacement account must not become the source of this operation.
    final fields = <String, dynamic>{
      'nickname': nickname.text.trim(),
      'signature': signature.text.trim(),
      'gender': gender,
      'birthday': birthday,
    };
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (avatarFile != null) {
        final upload = objectMap(
          await widget.app.api.uploadAvatar(avatarFile!),
        );
        if (!ownsPage) return;
        uploadedAvatar = '${upload['avatar'] ?? ''}';
        if (uploadedAvatar!.isEmpty) throw StateError('头像响应不完整');
        // The legacy upload endpoint already updates the avatar. Do not send
        // the same upload again if a subsequent profile mutation needs retry.
        avatarFile = null;
      }
      await widget.app.api.post('/front/api/user/update_profile', fields);
      if (!ownsPage) return;
      String? deferred;
      try {
        if (!widget.app.im.ready || widget.app.im.userId != owner) {
          throw StateError('聊天连接尚未就绪');
        }
        await widget.app.im.sdk.userManager.setSelfInfo(
          nickname: fields['nickname'] as String,
          faceURL: uploadedAvatar,
        );
      } catch (_) {
        deferred = '资料已保存，聊天头像与昵称同步稍有延迟';
      }
      if (!ownsPage) return;
      final current = objectMap(
        await widget.app.api.get('/front/api/user/profile'),
      );
      if (!ownsPage) return;
      final session = widget.app.vault.session;
      if (session != null) {
        await widget.app.vault.save(
          session.merge({
            for (final key in [
              'nickname',
              'signature',
              'gender',
              'birthday',
              'avatar',
            ])
              if (current.containsKey(key)) key: current[key],
          }),
        );
      }
      if (mounted && ownsPage) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(deferred ?? '资料已保存')));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (ownsPage) setState(() => error = friendlyError(e));
    } finally {
      if (ownsPage) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('编辑资料')),
      body: Form(
        key: form,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Center(
              child: avatarFile == null
                  ? UserAvatar(
                      name: nickname.text,
                      url: widget.app.api.origins.mediaUrl(
                        uploadedAvatar ?? '${widget.profile['avatar'] ?? ''}',
                      ),
                      radius: 42,
                    )
                  : CircleAvatar(
                      radius: 42,
                      backgroundImage: FileImage(File(avatarFile!)),
                    ),
            ),
            TextButton(
              onPressed: busy ? null : pickAvatar,
              child: const Text('更换头像'),
            ),
            SelectableText(
              'Halo号：${widget.profile['registration_no'] ?? '—'}',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            TextFormField(
              controller: nickname,
              enabled: !busy,
              maxLength: 32,
              decoration: const InputDecoration(labelText: '昵称'),
              validator: (value) =>
                  (value ?? '').trim().isEmpty ? '请填写昵称' : null,
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<int>(
              initialValue: gender,
              decoration: const InputDecoration(labelText: '性别'),
              items: const [
                DropdownMenuItem(value: 0, child: Text('保密')),
                DropdownMenuItem(value: 1, child: Text('男')),
                DropdownMenuItem(value: 2, child: Text('女')),
              ],
              onChanged: busy
                  ? null
                  : (value) => setState(() => gender = value ?? 0),
            ),
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('生日'),
              subtitle: Text(birthday.isEmpty ? '未设置' : birthday),
              trailing: birthday.isEmpty
                  ? const Icon(Icons.calendar_month)
                  : IconButton(
                      tooltip: '清除生日',
                      onPressed: busy
                          ? null
                          : () => setState(() => birthday = ''),
                      icon: const Icon(Icons.clear),
                    ),
              onTap: busy
                  ? null
                  : () async {
                      final now = DateTime.now(), first = DateTime(1900);
                      var initial =
                          DateTime.tryParse(birthday) ??
                          DateTime(now.year - 20, 1, 1);
                      if (initial.isBefore(first) || initial.isAfter(now)) {
                        initial = now;
                      }
                      final value = await showDatePicker(
                        context: context,
                        initialDate: initial,
                        firstDate: first,
                        lastDate: now,
                      );
                      if (mounted && value != null) {
                        setState(
                          () => birthday =
                              '${value.year}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}',
                        );
                      }
                    },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: signature,
              enabled: !busy,
              maxLength: 200,
              minLines: 3,
              maxLines: 5,
              decoration: const InputDecoration(labelText: '个性签名'),
            ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              ),
            FilledButton(
              onPressed: busy ? null : save,
              child: Text(busy ? '保存中…' : '保存'),
            ),
          ],
        ),
      ),
    ),
  );
}
