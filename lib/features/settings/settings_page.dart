import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart' as launcher;

import '../../app/providers.dart';
import '../../core/app_version.dart';
import '../../core/boot/orchestrator.dart';
import '../../core/config/config_model.dart';
import '../../core/io/logging.dart';
import '../../domain/models/repo_ref.dart';
import '../../domain/models/snapshot_scope.dart';
import '../common/widgets.dart';
import '../speed/speed_ui.dart';
import '../update/update_ui.dart';
import 'library_section.dart';
import 'token_section.dart';

Future<void> _openExternal(BuildContext context, String url) async {
  try {
    final ok = await launcher.launchUrl(
      Uri.parse(url),
      mode: launcher.LaunchMode.externalApplication,
    );
    if (!ok) throw StateError('无法打开链接');
  } catch (_) {
    await Clipboard.setData(ClipboardData(text: url));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法打开浏览器，已复制：$url')),
      );
    }
  }
}

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  /// 只记一次，方便排查"设置页打不开"到底是没进来还是构建失败。
  static bool _loggedOnce = false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!_loggedOnce) {
      _loggedOnce = true;
      Log.i('ui', '设置页已渲染');
    }
    final store = ref.watch(configStoreProvider);
    final config = store.value;
    final controller = ref.watch(controllerProvider);
    final services = ref.watch(servicesProvider);

    Future<void> patch(AppConfig Function(AppConfig) mutate) => store.update(mutate);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 48),
      children: [
        SectionCard(
          title: '启动模式',
          icon: Icons.play_circle_outline,
          children: [
            RadioListTile<LaunchMode>(
              value: LaunchMode.online,
              groupValue: config.launch.mode,
              contentPadding: EdgeInsets.zero,
              title: const Text('在线优先（推荐）'),
              subtitle: const Text('网络为准，缓存只用于秒开与兜底'),
              onChanged: (v) => patch((c) => c.copyWith(launch: c.launch.copyWith(mode: v))),
            ),
            RadioListTile<LaunchMode>(
              value: LaunchMode.local,
              groupValue: config.launch.mode,
              contentPadding: EdgeInsets.zero,
              title: const Text('本地优先'),
              subtitle: const Text('直接打开本地快照；断网也能读'),
              onChanged: (v) => patch((c) => c.copyWith(launch: c.launch.copyWith(mode: v))),
            ),
            if (config.launch.mode == LaunchMode.local) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: config.launch.autoSyncOnLocal,
                onChanged: (v) => patch((c) => c.copyWith(launch: c.launch.copyWith(autoSyncOnLocal: v))),
                title: const Text('打开本地时联网自动同步'),
                subtitle: const Text('后台静默增量更新，不打断阅读'),
              ),
              if (config.launch.autoSyncOnLocal)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: config.launch.autoSyncWifiOnly,
                  onChanged: (v) => patch((c) => c.copyWith(launch: c.launch.copyWith(autoSyncWifiOnly: v))),
                  title: const Text('仅 WiFi 自动同步'),
                  subtitle: const Text('蜂窝网络下推迟到下次 WiFi'),
                ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '资料库',
          icon: Icons.folder_open_rounded,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('仓库地址'),
              subtitle: Text(
                config.repo.url.trim().isEmpty ? '未设置（点击填写）' : config.repo.url,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final value = await _promptText(context, '仓库地址', config.repo.url);
                if (value == null || value.trim().isEmpty) return;
                final parsed = RepoRef.tryParse(value.trim());
                final url = parsed?.htmlUrl ?? value.trim();
                await patch((c) {
                  final saved = _withSaved(c.repo.saved, url);
                  return c.copyWith(repo: c.repo.copyWith(url: url, branch: '', saved: saved));
                });
                await controller.reloadWithConfig();
              },
            ),
            const Divider(height: 8),
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  Text('常用资料库', style: Theme.of(context).textTheme.titleSmall),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _addRepo(context, patch, controller),
                    icon: const Icon(Icons.add, size: 18),
                    label: const Text('添加'),
                  ),
                ],
              ),
            ),
            for (final url in _savedUrls(config))
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  url == config.repo.url ? Icons.check_circle_rounded : Icons.public_rounded,
                  size: 18,
                  color: url == config.repo.url ? Theme.of(context).colorScheme.primary : null,
                ),
                title: Text(
                  RepoRef.tryParse(url)?.fullName ?? url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(url, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: PopupMenuButton<String>(
                  tooltip: '管理',
                  onSelected: (value) {
                    if (value == 'switch') {
                      _switchRepo(patch, controller, url);
                    } else if (value == 'delete') {
                      _deleteRepo(context, patch, controller, config, url);
                    }
                  },
                  itemBuilder: (context) => [
                    if (url != config.repo.url)
                      const PopupMenuItem(value: 'switch', child: Text('切换到这个仓库')),
                    const PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
                onTap: url == config.repo.url ? null : () => _switchRepo(patch, controller, url),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('切换分支'),
              subtitle: Text(
                config.repo.branch.isEmpty
                    ? '自动探测（default_branch → main → master）${controller.ref.isEmpty ? '' : ' · 当前 ${controller.ref}'}'
                    : '${config.repo.branch}${controller.ref.isEmpty ? '' : ' · 当前 ${controller.ref}'}',
              ),
              trailing: const Icon(Icons.swap_horiz_rounded, size: 20),
              onTap: () async {
                var branches = const <String>[];
                try {
                  branches = await controller.branches();
                } catch (_) {}
                if (!context.mounted) return;
                final choice = await showDialog<String>(
                  context: context,
                  builder: (ctx) => SimpleDialog(
                    title: const Text('切换分支'),
                    children: [
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, ''),
                        child: const Text('自动（跟随默认分支）'),
                      ),
                      for (final b in branches)
                        SimpleDialogOption(
                          onPressed: () => Navigator.pop(ctx, b),
                          child: Text(b, style: TextStyle(fontWeight: b == controller.ref ? FontWeight.w700 : null)),
                        ),
                      SimpleDialogOption(
                        onPressed: () => Navigator.pop(ctx, '__manual__'),
                        child: const Text('手动输入分支名…'),
                      ),
                    ],
                  ),
                );
                if (!context.mounted || choice == null) return;
                var value = choice;
                if (value == '__manual__') {
                  final typed = await _promptText(context, '分支名（留空=自动）', config.repo.branch);
                  if (typed == null) return;
                  value = typed.trim();
                }
                await patch((c) => c.copyWith(repo: c.repo.copyWith(branch: value)));
                await controller.reloadWithConfig();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.fork.enabled,
              onChanged: (v) => patch((c) => c.copyWith(fork: c.fork.copyWith(enabled: v))),
              title: const Text('fork 故障转移'),
              subtitle: Text('取前 ${config.fork.count} 个 fork，根级相似度阈值 ${(config.fork.similarity * 100).toStringAsFixed(0)}%'),
            ),
            Slider(
              value: config.fork.similarity.clamp(0.1, 0.95),
              min: 0.1,
              max: 0.95,
              divisions: 17,
              label: '${(config.fork.similarity * 100).toStringAsFixed(0)}%',
              onChanged: (v) => patch((c) => c.copyWith(fork: c.fork.copyWith(similarity: v))),
            ),
            Text(
              '当前命中源：${controller.displaySource} · 上一篇：${controller.nav.dfsOrder.length} 篇已入图',
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '浏览与下载',
          icon: Icons.folder_copy_outlined,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.browse.lenient,
              onChanged: (v) async {
                await patch((c) => c.copyWith(browse: c.browse.copyWith(lenient: v)));
                controller.rebuildTreeForMode();
              },
              title: const Text('宽容模式'),
              subtitle: Text(
                config.browse.lenient ? '当前：宽容模式 -- 显示所有文件' : '当前：严格模式 -- 仅显示文章',
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '完整文件树；文本文件直接打开，其他文件下载到本地查看。',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.outline),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('下载保存目录'),
              subtitle: Text(
                config.browse.downloadDir.isEmpty
                    ? '默认：${services.download.defaultDirLabel}'
                    : config.browse.downloadDir,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(
                  context,
                  '下载保存目录（留空 = 默认）',
                  config.browse.downloadDir,
                );
                if (v == null) return;
                await patch((c) => c.copyWith(browse: c.browse.copyWith(downloadDir: v.trim())));
              },
            ),
            Text(
              'Android 10 及以上保存到公共 Download 目录；更早版本首次下载会申请存储权限。',
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.outline),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const LibrarySection(),
        const SizedBox(height: 12),
        const TokenSection(),
        const SizedBox(height: 12),
        const SpeedPanel(),
        const SizedBox(height: 12),
        SectionCard(
          title: '加速设置',
          icon: Icons.settings_ethernet_rounded,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.accel.enabled,
              onChanged: (v) => patch((c) => c.copyWith(accel: c.accel.copyWith(enabled: v))),
              title: const Text('自动测速'),
              subtitle: const Text('仅影响切换建议，不影响正文可读性'),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.accel.popupAfterTest,
              onChanged: (v) => patch((c) => c.copyWith(accel: c.accel.copyWith(popupAfterTest: v))),
              title: const Text('测速完成后弹出选择框'),
              subtitle: const Text('关闭后只弹 Snackbar 轻提示'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('测速间隔'),
              subtitle: Text('${config.accel.intervalMin} 分钟'),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(context, '测速间隔（分钟）', '${config.accel.intervalMin}');
                final minutes = int.tryParse(v ?? '');
                if (minutes == null) return;
                await patch((c) => c.copyWith(accel: c.accel.copyWith(intervalMin: minutes)));
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('并发 / 超时'),
              subtitle: Text('${config.accel.concurrency} 并发 · ${config.accel.timeoutMs} ms'),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(context, '并发,超时ms', '${config.accel.concurrency},${config.accel.timeoutMs}');
                if (v == null) return;
                final parts = v.split(',');
                if (parts.length != 2) return;
                final c = int.tryParse(parts[0].trim());
                final t = int.tryParse(parts[1].trim());
                if (c == null || t == null) return;
                await patch((x) => x.copyWith(accel: x.accel.copyWith(concurrency: c, timeoutMs: t)));
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('手动指定 IP'),
              subtitle: Text(config.accel.manualIp.isEmpty ? '未指定' : config.accel.manualIp),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(context, 'IP（留空=不指定）', config.accel.manualIp);
                if (v == null) return;
                await patch((c) => c.copyWith(accel: c.accel.copyWith(manualIp: v.trim())));
                final ip = v.trim();
                if (ip.isEmpty) {
                  await services.speed.clear();
                  return;
                }
                final run = await services.speed.loadLatest();
                final matches = run?.candidates.where((c) => c.ip == ip).toList() ?? const [];
                if (matches.isNotEmpty) await services.speed.apply(matches.first);
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.accel.chinazEnabled,
              onChanged: (v) => patch((c) => c.copyWith(accel: c.accel.copyWith(chinazEnabled: v))),
              title: const Text('使用站长工具候选池'),
              subtitle: const Text('只作为候选来源，延迟数值以自己实测为准'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自定义 hosts 订阅'),
              subtitle: Text(config.accel.userHostsUrl.isEmpty ? '未配置（默认关闭）' : config.accel.userHostsUrl),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(context, '订阅 URL（留空=关闭）', config.accel.userHostsUrl);
                if (v == null) return;
                await patch((c) => c.copyWith(accel: c.accel.copyWith(userHostsUrl: v.trim())));
              },
            ),
            for (final m in config.accel.mirrors)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: m.enabled,
                title: Text(m.label),
                subtitle: Text(m.tpl, maxLines: 1, overflow: TextOverflow.ellipsis),
                onChanged: (v) => patch((c) {
                  final list = c.accel.mirrors
                      .map((e) => e.label == m.label ? e.copyWith(enabled: v) : e)
                      .toList();
                  return c.copyWith(accel: c.accel.copyWith(mirrors: list));
                }),
              ),
            TextButton.icon(
              onPressed: () async {
                final tpl = await _promptText(context, '新镜像模板（含 {owner}{repo}{branch}{path}）', 'https://example.com/{owner}/{repo}/{branch}/{path}');
                if (tpl == null || !tpl.contains('{')) return;
                await patch(
                  (c) => c.copyWith(
                    accel: c.accel.copyWith(
                      mirrors: [...c.accel.mirrors, MirrorConfig(label: '自定义 ${c.accel.mirrors.length + 1}', tpl: tpl.trim())],
                    ),
                  ),
                );
              },
              icon: const Icon(Icons.add, size: 18),
              label: const Text('新增镜像站'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '阅读与缓存',
          icon: Icons.menu_book_outlined,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('缓存有效期'),
              subtitle: Text('${config.cache.ttlMin} 分钟'),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(context, '缓存 TTL（分钟）', '${config.cache.ttlMin}');
                final n = int.tryParse(v ?? '');
                if (n == null) return;
                await patch((c) => c.copyWith(cache: c.cache.copyWith(ttlMin: n)));
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.prefetch.enabled,
              onChanged: (v) => patch((c) => c.copyWith(prefetch: c.prefetch.copyWith(enabled: v))),
              title: const Text('邻接预取'),
              subtitle: Text('WiFi ${config.prefetch.wifiConcurrency} 并发 / 蜂窝 ${config.prefetch.cellConcurrency} 并发'),
            ),
            Slider(
              value: config.ui.fontSize.clamp(12, 24),
              min: 12,
              max: 24,
              divisions: 12,
              label: '${config.ui.fontSize.toStringAsFixed(0)} px',
              onChanged: (v) => patch((c) => c.copyWith(ui: c.ui.copyWith(fontSize: v))),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: config.ui.qualityBadges,
              onChanged: (v) => patch((c) => c.copyWith(ui: c.ui.copyWith(qualityBadges: v))),
              title: const Text('显示完整性角标'),
              subtitle: const Text('关闭后目录不再降饱和'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('清理缓存'),
              subtitle: Text('正文 ${controller.cachedDocCount} 篇 · 附件目录独立'),
              trailing: TextButton(
                onPressed: () async {
                  await services.store.x('DELETE FROM doc_bodies');
                  await services.store.x('DELETE FROM docs_fts');
                  await services.media.clear();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('缓存已清理')));
                },
                child: const Text('清理'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '外观',
          icon: Icons.palette_outlined,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('主题'),
              trailing: DropdownButton<String>(
                value: config.ui.theme,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(value: 'system', child: Text('跟随系统')),
                  DropdownMenuItem(value: 'light', child: Text('浅色')),
                  DropdownMenuItem(value: 'dark', child: Text('深色')),
                ],
                onChanged: (v) => patch((c) => c.copyWith(ui: c.ui.copyWith(theme: v))),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('正文字体'),
              trailing: SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'sans', label: Text('无衬线')),
                  ButtonSegment(value: 'serif', label: Text('衬线')),
                ],
                selected: {config.ui.fontFamily},
                onSelectionChanged: (s) => patch((c) => c.copyWith(ui: c.ui.copyWith(fontFamily: s.first))),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('行高'),
              subtitle: Slider(
                value: config.ui.lineHeight.clamp(1.2, 2.4),
                min: 1.2,
                max: 2.4,
                divisions: 12,
                label: config.ui.lineHeight.toStringAsFixed(2),
                onChanged: (v) => patch((c) => c.copyWith(ui: c.ui.copyWith(lineHeight: v))),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '数据与诊断',
          icon: Icons.storage_rounded,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('导出配置'),
              subtitle: const Text('复制 JSON 到剪贴板'),
              trailing: const Icon(Icons.copy_outlined, size: 18),
              onTap: () async {
                await Clipboard.setData(ClipboardData(text: store.exportJson()));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('配置已复制')));
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('导入配置'),
              subtitle: const Text('粘贴 JSON，容错解析'),
              trailing: const Icon(Icons.download_outlined, size: 18),
              onTap: () async {
                final raw = await _promptText(context, '粘贴配置 JSON', '{}');
                if (raw == null) return;
                final ok = await store.importJson(raw);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ok ? '导入成功' : '导入失败：JSON 不合法')));
                if (ok) await controller.reloadWithConfig();
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('导出日志'),
              subtitle: Text('${Log.entries.length} 条 · ${services.paths.displayRoot}'),
              trailing: const Icon(Icons.bug_report_outlined, size: 18),
              onTap: () async {
                final text = await Log.export();
                await Clipboard.setData(ClipboardData(text: text));
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('日志已复制')));
              },
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('性能自检'),
              subtitle: Text('首屏 ${controller.firstPaintMs}ms · 网络树 ${controller.networkTreeMs}ms · ${controller.docCount} 篇'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('恢复默认设置'),
              trailing: TextButton(
                onPressed: () async {
                  await store.reset();
                  await controller.reloadWithConfig();
                },
                child: const Text('重置'),
              ),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('检查更新'),
              subtitle: Text('当前版本 ${AppVersion.current}'),
              trailing: TextButton(
                onPressed: () => _checkUpdate(context, ref),
                child: const Text('检查'),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'DocHarbor ${AppVersion.current} · 本地优先/在线优先双模式 · 数据目录 ${services.paths.portable ? '便携（exe 同级 data/）' : '系统应用目录'}',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '快照范围默认值',
          icon: Icons.download_for_offline_outlined,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('体积上限'),
              subtitle: Text(
                config.snapshot.unlimited ? '不限（只受磁盘剩余空间限制）' : '${config.snapshot.maxMb} MB',
              ),
              trailing: const Icon(Icons.edit_outlined, size: 18),
              onTap: () async {
                final v = await _promptText(
                  context,
                  '快照上限 MB（0 或留空 = 不限）',
                  config.snapshot.unlimited ? '0' : '${config.snapshot.maxMb}',
                );
                if (v == null) return;
                final mb = v.trim().isEmpty ? 0 : (int.tryParse(v.trim()) ?? 0);
                await patch((c) => c.copyWith(snapshot: c.snapshot.copyWith(maxMb: mb < 0 ? 0 : mb)));
              },
            ),
            for (final scope in SnapshotScope.values)
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: Text(scope.label),
                trailing: Text(controller.estimate(scope).humanBytes),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SectionCard(
          title: '作者与项目',
          icon: Icons.person_outline_rounded,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const CircleAvatar(child: Icon(Icons.person_rounded)),
              title: const Text('作者：yaboyabo483'),
              subtitle: const Text('GitHub 主页 · github.com/yaboyabo483'),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openExternal(context, 'https://github.com/yaboyabo483'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.code_rounded),
              title: const Text('项目仓库'),
              subtitle: const Text('github.com/yaboyabo483/DocHarbor'),
              trailing: const Icon(Icons.open_in_new_rounded, size: 18),
              onTap: () => _openExternal(context, 'https://github.com/yaboyabo483/DocHarbor'),
            ),
          ],
        ),
      ],
    );
  }

  List<String> _savedUrls(AppConfig config) {
    final out = <String>[...config.repo.saved];
    final active = config.repo.url.trim();
    if (active.isNotEmpty && !out.contains(active)) out.insert(0, active);
    return out;
  }

  List<String> _withSaved(List<String> saved, String url) {
    final out = <String>[...saved];
    if (!out.contains(url)) out.add(url);
    return out;
  }

  Future<void> _switchRepo(
    Future<void> Function(AppConfig Function(AppConfig)) patch,
    RepoController controller,
    String url,
  ) async {
    await patch((c) {
      return c.copyWith(
        repo: c.repo.copyWith(url: url, branch: '', saved: _withSaved(c.repo.saved, url)),
      );
    });
    await controller.reloadWithConfig();
  }

  Future<void> _addRepo(
    BuildContext context,
    Future<void> Function(AppConfig Function(AppConfig)) patch,
    RepoController controller,
  ) async {
    final value = await _promptText(context, '添加在线仓库', 'https://github.com/owner/repo');
    if (value == null || value.trim().isEmpty) return;
    final parsed = RepoRef.tryParse(value.trim());
    if (parsed == null || !parsed.isConfigured) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('看不懂这个仓库地址')));
      }
      return;
    }
    await _switchRepo(patch, controller, parsed.htmlUrl);
  }

  Future<void> _deleteRepo(
    BuildContext context,
    Future<void> Function(AppConfig Function(AppConfig)) patch,
    RepoController controller,
    AppConfig config,
    String url,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除资料库'),
        content: Text('从常用列表移除 $url？本地缓存不会被删除。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('删除')),
        ],
      ),
    );
    if (ok != true) return;
    final remaining = config.repo.saved.where((e) => e != url).toList();
    final active = config.repo.url;
    final next = active == url ? (remaining.isEmpty ? '' : remaining.first) : active;
    await patch((c) => c.copyWith(repo: c.repo.copyWith(url: next, branch: '', saved: remaining)));
    await controller.reloadWithConfig();
  }

  Future<void> _checkUpdate(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(const SnackBar(content: Text('正在检查更新…')));
    final service = ref.read(updateServiceProvider);
    final release = await service.latest();
    if (!context.mounted) return;
    if (service.lastFailed) {
      messenger.showSnackBar(const SnackBar(content: Text('检查更新失败，请检查网络或加速节点')));
      return;
    }
    if (release == null || !release.isNewer) {
      messenger.showSnackBar(SnackBar(content: Text('已是最新版本 ${AppVersion.current}')));
      return;
    }
    await showUpdateDialog(context, release);
  }

  Future<String?> _promptText(BuildContext context, String title, String initial) {
    final controller = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: null,
          decoration: const InputDecoration(hintText: '输入后确认'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(controller.text), child: const Text('确定')),
        ],
      ),
    );
  }
}
