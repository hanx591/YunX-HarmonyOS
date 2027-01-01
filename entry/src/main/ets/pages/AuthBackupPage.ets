/*
 * YunX (云析) 鸿蒙版 - 认证备份页
 * Copyright (C) 2026 CYQawa  (AGPL-3.0)
 *
 * 从「设置 → 认证备份」进入。导出所有已登录网盘/视频平台的认证信息，
 * 使用备份口令 AES-256-GCM 加密后保存为用户自选文件；换机后选择该文件并输入口令恢复。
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
  @State password: string = '';
  @State busy: boolean = false;
  @State busyText: string = '';
  @State loggedCount: number = 0;
  @State lastSummary: string = '';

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
            this.passwordCard()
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

      Text('导出所有已登录网盘和视频平台的 Cookie / 令牌，并使用备份口令加密保存。')
        .fontSize(Type.sub)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')
      Text('导入只恢复备份中出现的平台，不会清除未在备份里的登录状态。')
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
  passwordCard() {
    Column({ space: 10 }) {
      Text('备份口令')
        .fontSize(Type.body)
        .fontWeight(Weight.medium)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')
      TextInput({ text: this.password, placeholder: '至少 8 位，用于加密与解密' })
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
        })
      Text('口令不会保存；忘记口令将无法恢复备份。')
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
        this.exportAuth();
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
        this.importAuth();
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

  private async exportAuth(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.password.length < 8) {
      this.toast('备份口令至少 8 位');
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
      this.busyText = '正在加密备份…';
      const plain: string = AuthBackup.exportJson();
      const encrypted: string = await AuthCrypto.encrypt(plain, this.password);
      const file = fs.openSync(uris[0], fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        fs.writeSync(file.fd, encrypted);
      } finally {
        fs.closeSync(file);
      }
      this.lastSummary = `已导出 ${count} 个平台的登录状态`;
      this.password = '';
      this.toast(this.lastSummary);
    } catch (e) {
      const err = e as Error;
      Log.warn(`导出认证备份失败：${err.message}`);
      this.toast(`导出失败：${err.message}`);
    } finally {
      this.busy = false;
      this.busyText = '';
    }
  }

  private async importAuth(): Promise<void> {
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
      let plain: string = content;
      if (AuthCrypto.isEncrypted(content)) {
        if (this.password.length === 0) {
          this.toast('请输入备份口令');
          return;
        }
        this.busyText = '正在解密备份…';
        try {
          plain = await AuthCrypto.decrypt(content, this.password);
        } catch (e) {
          this.toast((e as Error).message);
          return;
        }
      }
      this.busyText = '正在恢复登录状态…';
      let result: AuthBackupResult;
      try {
        result = AuthBackup.importJson(plain);
      } catch (e) {
        this.toast(`导入失败：${(e as Error).message}`);
        return;
      }
      if (result.total() === 0) {
        this.toast('备份文件里没有可导入的登录状态');
        return;
      }
      this.lastSummary = `已恢复 ${result.netdisk} 个网盘、${result.video} 个视频平台` +
        (result.skipped > 0 ? `（跳过 ${result.skipped} 项）` : '');
      this.password = '';
      this.refreshCount();
      this.toast(this.lastSummary);
    } catch (e) {
      const err = e as Error;
      Log.warn(`导入认证备份失败：${err.message}`);
      this.toast(`导入失败：${err.message}`);
    } finally {
      this.busy = false;
      this.busyText = '';
    }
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
