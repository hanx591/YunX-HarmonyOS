/*
 * YunX (云析) 鸿蒙版 - 认证备份页
 * Copyright (C) 2026 CYQawa  (AGPL-3.0)
 *
 * 从「设置 → 认证备份」进入。交互顺序与 Android 端一致：
 * 1. 导出先选择保存位置，再输入备份口令；口令至少 8 位，AES-256-GCM 加密后写入文件；
 * 2. 导入先选择备份文件；加密文件再输入口令，明文 JSON 直接恢复。
 * 导出/导入只包含登录状态（Cookie / 令牌），不修改主题、下载目录等普通设置。
 */

import { promptAction, router } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { picker, fileIo as fs } from '@kit.CoreFileKit';
import { AuthBackup, AuthBackupResult } from '../common/AuthBackup';
import { AuthCrypto } from '../common/AuthCrypto';
import { utf8Decode } from '../common/Utf8';
import { Log } from '../common/Log';
import { AppTheme, HEADER_CONTENT_HEIGHT } from '../common/SystemBar';
import { Type, Weight } from '../common/Type';
import { GlassBackground } from '../common/GlassBackground';
import { LineIcon } from '../common/LineIcon';

function backupStamp(): string {
  const d: Date = new Date();
  const pad = (n: number): string => n < 10 ? `0${n}` : `${n}`;
  return `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}_` +
    `${pad(d.getHours())}${pad(d.getMinutes())}${pad(d.getSeconds())}`;
}

@Entry
@Component
struct AuthBackupPage {
  @StorageProp('isDarkMode') isDark: boolean = false;
  @StorageProp('sys_status_bar_height') statusBarH: number = 38;
  @StorageProp('sys_nav_bar_height') navBarH: number = 20;
  @State busy: boolean = false;
  @State busyText: string = '';
  @State loggedCount: number = 0;
  @State lastSummary: string = '';
  @State showPasswordSheet: boolean = false;
  @State password: string = '';
  @State sheetMode: string = 'export';
  @State sheetError: string = '';
  @State pendingUri: string = '';
  @State pendingContent: string = '';

  aboutToAppear(): void {
    this.refreshCount();
  }

  onPageShow(): void {
    this.refreshCount();
  }

  build() {
    Stack() {
      GlassBackground()
      Column() {
        this.header()
        Scroll() {
          Column({ space: 14 }) {
            this.infoCard()
            this.actionCard()
            if (this.lastSummary.length > 0) {
              this.resultCard()
            }
          }
          .width('100%')
          .padding({ left: 24, right: 24, top: 12, bottom: Math.max(32, this.navBarH + 12) })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.pageBg(this.isDark))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .bindSheet(this.showPasswordSheet, this.passwordSheet(), {
      height: SheetSize.MEDIUM,
      showClose: false,
      dragBar: true,
      backgroundColor: AppTheme.cardBg(this.isDark),
      onDisappear: () => {
        this.showPasswordSheet = false;
        this.pendingUri = '';
        this.pendingContent = '';
        this.password = '';
        this.sheetError = '';
      }
    })
  }

  @Builder
  header() {
    Column() {
      Blank().height(this.statusBarH).hitTestBehavior(HitTestMode.None)
      Row({ space: 10 }) {
        Button() {
          LineIcon({ name: 'back', iconSize: 18, tone: 'muted' })
        }
        .width(34)
        .height(34)
        .padding(0)
        .backgroundColor(AppTheme.glassBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .onClick(() => {
          router.back();
        })

        Text('认证备份')
          .fontSize(Type.title)
          .fontWeight(Weight.strong)
          .fontColor(AppTheme.textPrimary(this.isDark))
      }
      .width('100%')
      .height(HEADER_CONTENT_HEIGHT)
      .padding({ left: 24, right: 24 })
    }
    .width('100%')
  }

  @Builder
  infoCard() {
    Column({ space: 10 }) {
      Row({ space: 12 }) {
        Column() {
          LineIcon({ name: 'shield', iconSize: 20, tone: 'brand' })
        }
        .width(40)
        .height(40)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(AppTheme.brandTint(this.isDark))
        .borderRadius(12)

        Column({ space: 2 }) {
          Text('备份登录状态')
            .fontSize(Type.head)
            .fontWeight(Weight.medium)
            .fontColor(AppTheme.textPrimary(this.isDark))
          Text(this.loggedCount > 0 ? `当前已登录 ${this.loggedCount} 个平台` : '当前没有已登录的平台')
            .fontSize(Type.cap)
            .fontColor(AppTheme.textSecondary(this.isDark))
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')

      Text('导出所有已登录网盘和视频平台的 Cookie / 令牌；先选择保存位置，再输入备份口令加密。')
        .fontSize(Type.sub)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')
      Text('导入只恢复备份中出现的平台，不会清除未在备份里的登录状态。')
        .fontSize(Type.cap)
        .fontColor(AppTheme.textSecondary(this.isDark))
        .width('100%')
      Text('备份仅加密保存在本地，不上传服务器；部分账号可能无法恢复。')
        .fontSize(Type.cap)
        .fontColor(AppTheme.textSecondary(this.isDark))
        .width('100%')
    }
    .width('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(AppTheme.glassBg(this.isDark))
    .borderRadius(18)
    .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
    .shadow({ radius: 14, color: AppTheme.glassShadow(this.isDark), offsetY: 3 })
    .clip(true)
  }

  @Builder
  actionCard() {
    Column({ space: 10 }) {
      if (this.busy) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(18)
            .height(18)
            .color(AppTheme.brand(this.isDark))
          Text(this.busyText)
            .fontSize(Type.sub)
            .fontColor(AppTheme.textSecondary(this.isDark))
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 2, bottom: 2 })
      }

      Button() {
        Row({ space: 8 }) {
          LineIcon({ name: 'download', iconSize: 16, tone: 'white' })
          Text('导出认证备份')
            .fontSize(Type.body)
            .fontWeight(Weight.medium)
            .fontColor(Color.White)
        }
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height(46)
      .backgroundColor(AppTheme.buttonBg(this.isDark))
      .borderRadius(14)
      .enabled(!this.busy)
      .onClick(() => {
        this.beginExport();
      })

      Button() {
        Row({ space: 8 }) {
          LineIcon({ name: 'archive', iconSize: 16, tone: 'brand' })
          Text('导入认证备份')
            .fontSize(Type.body)
            .fontWeight(Weight.medium)
            .fontColor(AppTheme.brand(this.isDark))
        }
        .justifyContent(FlexAlign.Center)
      }
      .width('100%')
      .height(46)
      .backgroundColor(AppTheme.brandTint(this.isDark))
      .borderRadius(14)
      .enabled(!this.busy)
      .onClick(() => {
        this.beginImport();
      })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(AppTheme.glassBg(this.isDark))
    .borderRadius(18)
    .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
    .shadow({ radius: 14, color: AppTheme.glassShadow(this.isDark), offsetY: 3 })
    .clip(true)
  }

  @Builder
  passwordSheet() {
    Column({ space: 14 }) {
      Text(this.sheetMode === 'export' ? '设置备份口令' : '输入备份口令')
        .fontSize(Type.head)
        .fontWeight(Weight.medium)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')

      Text(this.sheetMode === 'export'
        ? '保存位置已选好。请设置至少 8 位的备份口令，导出文件会用该口令加密。'
        : '备份文件已加密，请输入导出时设置的备份口令。')
        .fontSize(Type.sub)
        .fontColor(AppTheme.textSecondary(this.isDark))
        .width('100%')

      TextInput({ text: this.password,
        placeholder: this.sheetMode === 'export' ? '备份口令（至少 8 位）' : '导出时设置的备份口令' })
        .type(InputType.Password)
        .height(44)
        .width('100%')
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .fontSize(Type.body)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .placeholderColor(AppTheme.textSecondary(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .enabled(!this.busy)
        .onChange((value: string) => {
          this.password = value;
          if (this.sheetError.length > 0) {
            this.sheetError = '';
          }
        })

      if (this.sheetError.length > 0) {
        Text(this.sheetError)
          .fontSize(Type.cap)
          .fontColor('#D9485F')
          .width('100%')
      }

      if (this.busy) {
        Row({ space: 8 }) {
          LoadingProgress()
            .width(16)
            .height(16)
            .color(AppTheme.brand(this.isDark))
          Text(this.busyText)
            .fontSize(Type.cap)
            .fontColor(AppTheme.textSecondary(this.isDark))
        }
        .width('100%')
      }

      Row({ space: 10 }) {
        Button('取消')
          .fontSize(Type.sub)
          .height(42)
          .layoutWeight(1)
          .backgroundColor(AppTheme.chipBg(this.isDark))
          .fontColor(AppTheme.textPrimary(this.isDark))
          .borderRadius(12)
          .enabled(!this.busy)
          .onClick(() => {
            this.closeSheet();
          })

        Button(this.busy ? '处理中…' : (this.sheetMode === 'export' ? '加密并导出' : '解密并导入'))
          .fontSize(Type.sub)
          .fontWeight(Weight.medium)
          .height(42)
          .layoutWeight(1)
          .backgroundColor(AppTheme.buttonBg(this.isDark))
          .fontColor(Color.White)
          .borderRadius(12)
          .enabled(!this.busy)
          .onClick(() => {
            this.confirmSheet();
          })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 18, bottom: Math.max(24, this.navBarH + 12) })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  resultCard() {
    Text(this.lastSummary)
      .fontSize(Type.sub)
      .fontColor(AppTheme.textPrimary(this.isDark))
      .width('100%')
      .padding(14)
      .backgroundColor(AppTheme.glassBg(this.isDark))
      .borderRadius(18)
      .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
  }

  private refreshCount(): void {
    this.loggedCount = AuthBackup.countLoggedIn();
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  private closeSheet(): void {
    if (this.busy) {
      return;
    }
    this.showPasswordSheet = false;
    this.pendingUri = '';
    this.pendingContent = '';
    this.password = '';
    this.sheetError = '';
  }

  private async beginExport(): Promise<void> {
    if (this.busy) {
      return;
    }
    const count: number = AuthBackup.countLoggedIn();
    if (count === 0) {
      this.toast('当前没有可导出的登录状态');
      return;
    }
    this.busy = true;
    this.busyText = '正在选择保存位置…';
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const options = new picker.DocumentSaveOptions();
      options.newFileNames = [`yunx-auth-backup-${backupStamp()}.yunx`];
      const documentPicker = new picker.DocumentViewPicker(ctx);
      const uris: string[] = await documentPicker.save(options);
      if (uris.length === 0) {
        this.toast('已取消导出');
        return;
      }
      this.pendingUri = uris[0];
      this.pendingContent = '';
      this.sheetMode = 'export';
      this.password = '';
      this.sheetError = '';
      this.showPasswordSheet = true;
    } catch (e) {
      const err = e as Error;
      Log.warn(`选择导出位置失败：${err.message}`);
      this.toast(`选择导出位置失败：${err.message}`);
    } finally {
      this.busy = false;
      this.busyText = '';
    }
  }

  private async beginImport(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.busyText = '正在选择备份文件…';
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const options = new picker.DocumentSelectOptions();
      options.maxSelectNumber = 1;
      const documentPicker = new picker.DocumentViewPicker(ctx);
      const uris: string[] = await documentPicker.select(options);
      if (uris.length === 0) {
        this.toast('已取消导入');
        return;
      }
      this.busyText = '正在读取备份文件…';
      const content: string = this.readTextFile(uris[0]);
      if (content.trim().length === 0) {
        this.toast('备份文件为空');
        return;
      }
      if (AuthCrypto.isEncrypted(content)) {
        this.pendingUri = '';
        this.pendingContent = content;
        this.sheetMode = 'import';
        this.password = '';
        this.sheetError = '';
        this.showPasswordSheet = true;
        return;
      }
      this.busyText = '正在恢复登录状态…';
      this.importPlain(content);
    } catch (e) {
      const err = e as Error;
      Log.warn(`读取认证备份失败：${err.message}`);
      this.toast(`导入失败：${err.message}`);
    } finally {
      this.busy = false;
      this.busyText = '';
    }
  }

  private async confirmSheet(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.sheetError = '';
    if (this.sheetMode === 'export') {
      await this.confirmExport();
    } else {
      await this.confirmImport();
    }
  }

  private async confirmExport(): Promise<void> {
    if (this.password.length < 8) {
      this.sheetError = '备份口令至少 8 位';
      return;
    }
    this.busy = true;
    this.busyText = '正在加密备份…';
    try {
      const plain: string = AuthBackup.exportJson();
      const encrypted: string = await AuthCrypto.encrypt(plain, this.password);
      const file = fs.openSync(this.pendingUri, fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, encrypted);
      } finally {
        fs.closeSync(file);
      }
      const count: number = AuthBackup.countLoggedIn();
      this.showPasswordSheet = false;
      this.pendingUri = '';
      this.password = '';
      this.lastSummary = `已导出 ${count} 个平台的登录状态`;
      this.toast(this.lastSummary);
    } catch (e) {
      const err = e as Error;
      Log.warn(`导出认证备份失败：${err.message}`);
      this.sheetError = `导出失败：${err.message}`;
    } finally {
      this.busy = false;
      this.busyText = '';
    }
  }

  private async confirmImport(): Promise<void> {
    if (this.password.length === 0) {
      this.sheetError = '请输入备份口令';
      return;
    }
    this.busy = true;
    this.busyText = '正在解密备份…';
    try {
      const plain: string = await AuthCrypto.decrypt(this.pendingContent, this.password);
      this.busyText = '正在恢复登录状态…';
      const result: AuthBackupResult = AuthBackup.importJson(plain);
      if (result.total() === 0) {
        this.sheetError = '备份文件里没有可导入的登录状态';
        return;
      }
      this.showPasswordSheet = false;
      this.pendingContent = '';
      this.password = '';
      this.lastSummary = `已恢复 ${result.netdisk} 个网盘、${result.video} 个视频平台` +
        (result.skipped > 0 ? `（跳过 ${result.skipped} 项）` : '');
      this.refreshCount();
      this.toast(this.lastSummary);
    } catch (e) {
      const err = e as Error;
      this.sheetError = err.message;
    } finally {
      this.busy = false;
      this.busyText = '';
    }
  }

  private importPlain(plain: string): void {
    const result: AuthBackupResult = AuthBackup.importJson(plain);
    if (result.total() === 0) {
      this.toast('备份文件里没有可导入的登录状态');
      return;
    }
    this.lastSummary = `已恢复 ${result.netdisk} 个网盘、${result.video} 个视频平台` +
      (result.skipped > 0 ? `（跳过 ${result.skipped} 项）` : '');
    this.refreshCount();
    this.toast(this.lastSummary);
  }

  private readTextFile(uri: string): string {
    const file = fs.openSync(uri, fs.OpenMode.READ_ONLY);
    try {
      const size: number = fs.statSync(file.fd).size;
      if (size <= 0) {
        return '';
      }
      if (size > 4 * 1024 * 1024) {
        throw new Error('备份文件过大');
      }
      const data = new ArrayBuffer(size);
      const len: number = fs.readSync(file.fd, data);
      return utf8Decode(new Uint8Array(data, 0, len));
    } finally {
      fs.closeSync(file);
    }
  }
}
