/*
 * YunX (云析) 鸿蒙版 - 个人云盘管理（二级页）
 * Copyright (C) 2026 CYQawa  (AGPL-3.0)
 *
 * 从「我的 → 个人云盘」进入。
 * 支持夸克 / UC / 百度 / 123 云盘 / 迅雷：
 * - 查看空间配额（已用 / 总容量）
 * - 浏览目录与搜索过滤
 * - 获取直链并一键加入下载队列
 * - 新建文件夹、重命名、删除（二次确认）
 */

import { promptAction, router } from '@kit.ArkUI';
import { Log } from '../common/Log';
import { SettingsStore } from '../common/SettingsStore';
import { AppTheme, HEADER_CONTENT_HEIGHT } from '../common/SystemBar';
import { Type, Weight } from '../common/Type';
import { GlassBackground } from '../common/GlassBackground';
import { LineIcon } from '../common/LineIcon';
import { FileVisual } from '../common/FileVisual';
import { DownloadEngine } from '../download/DownloadEngine';
import { platformDisplayName, platformLogo, SharePlatform } from '../model/Platform';
import { ShareFile } from '../model/ShareModels';
import { DriveQuota, PersonalDriveApi } from '../platform/PersonalDriveApi';
import { PersonalDriveRegistry } from '../platform/PersonalDriveRegistry';
import { WebDavApi } from '../platform/WebDavApiImpl';
import { LoginSheet } from '../view/LoginSheet';

class DriveCrumb {
  id: string = '';
  name: string = '';

  constructor(id: string, name: string) {
    this.id = id;
    this.name = name;
  }
}

interface CloudDriveRouteParams {
  platform?: SharePlatform;
}

@Entry
@Component
struct CloudDrivePage {
  @StorageProp('isDarkMode') isDark: boolean = false;
  @StorageProp('sys_status_bar_height') statusBarH: number = 38;
  @StorageProp('sys_nav_bar_height') navBarH: number = 20;
  /** 登录/退出/换号后 SettingsStore 会递增 accountVersion；用它驱动页面实时刷新 */
  @StorageLink('accountVersion') @Watch('onAccountVersionChanged') accountVersion: number = 0;
  @State activePlatform: SharePlatform = SharePlatform.QUARK;
  @State loggedIn: boolean = false;
  @State files: ShareFile[] = [];
  @State crumbs: DriveCrumb[] = [];
  @State quota: DriveQuota | null = null;
  @State loading: boolean = false;
  @State errorMsg: string = '';
  @State searchKeyword: string = '';
  /** 文件列表长按进入多选下载 */
  @State multiSelect: boolean = false;
  @State selectedIds: string[] = [];
  private selectGuardUntil: number = 0;

  // 弹窗控制（单 bindSheet 分流）
  @State showLogin: boolean = false;
  @State showNewFolder: boolean = false;
  @State showRename: boolean = false;
  @State showWebDav: boolean = false;
  @State davUrl: string = '';
  @State davUser: string = '';
  @State davPass: string = '';
  @State folderNameInput: string = '';
  @State renameTarget: ShareFile | null = null;
  @State renameInput: string = '';
  @State submitting: boolean = false;
  /** 目录请求代次：切换平台/目录、刷新或登录后，旧请求的回写一律丢弃 */
  private loadSeq: number = 0;

  aboutToAppear(): void {
    // 从「个人云盘」网盘列表传入要打开的网盘；没有参数时兜底选第一个已登录平台
    const params = router.getParams() as CloudDriveRouteParams;
    if (params !== undefined && params !== null && params.platform !== undefined &&
      params.platform !== null && `${params.platform}`.length > 0) {
      this.activePlatform = params.platform;
    } else {
      const list = PersonalDriveRegistry.supportedPlatforms();
      for (let i = 0; i < list.length; i++) {
        if (SettingsStore.get().getCookie(list[i]).length > 0) {
          this.activePlatform = list[i];
          break;
        }
      }
    }
    this.loadCurrentDir();
  }

  /** 系统返回：多选先取消；子目录返回上一级；根目录交回页面栈返回网盘列表 */
  onBackPress(): boolean {
    if (this.showLogin || this.showNewFolder || this.showRename || this.showWebDav) {
      return false;
    }
    if (this.multiSelect) {
      this.exitMultiSelect();
      return true;
    }
    if (this.crumbs.length > 0) {
      this.goBackDir();
      return true;
    }
    return false;
  }

  build() {
    Stack() {
      GlassBackground()
      Column({ space: 0 }) {
        this.header()

        if (!this.loggedIn) {
          this.notLoggedInState()
        } else {
          Column({ space: 10 }) {
            if (this.quota !== null && this.quota.total > 0) {
              this.quotaCard()
            }
            this.toolbarRow()

            if (this.multiSelect) {
              this.multiSelectBar()
            }

            if (this.loading) {
              Column({ space: 10 }) {
                LoadingProgress()
                  .width(32)
                  .height(32)
                  .color(AppTheme.brand(this.isDark))
                Text('正在加载云盘文件…')
                  .fontSize(Type.sub)
                  .fontColor(AppTheme.textSecondary(this.isDark))
              }
              .width('100%')
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            } else if (this.errorMsg.length > 0) {
              Column({ space: 12 }) {
                LineIcon({ name: 'info', iconSize: 36, tone: 'danger' })
                Text(this.errorMsg)
                  .fontSize(Type.sub)
                  .fontColor(AppTheme.textSecondary(this.isDark))
                  .textAlign(TextAlign.Center)
                  .padding({ left: 24, right: 24 })
                Button('重试')
                  .fontSize(Type.sub)
                  .height(34)
                  .padding({ left: 18, right: 18 })
                  .backgroundColor(AppTheme.buttonBg(this.isDark))
                  .fontColor(Color.White)
                  .borderRadius(17)
                  .onClick(() => {
                    this.loadCurrentDir();
                  })
              }
              .width('100%')
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            } else if (this.filteredFiles().length === 0) {
              Column({ space: 10 }) {
                LineIcon({ name: 'folder', iconSize: 38, tone: 'muted' })
                Text(this.searchKeyword.length > 0 ? '没有匹配的文件' : '当前目录为空')
                  .fontSize(Type.sub)
                  .fontColor(AppTheme.textSecondary(this.isDark))
              }
              .width('100%')
              .layoutWeight(1)
              .justifyContent(FlexAlign.Center)
            } else {
              Column() {
                List({ space: 0 }) {
                  ForEach(this.filteredFiles(), (item: ShareFile, index: number) => {
                    ListItem() {
                      Column() {
                        this.fileRow(item)
                        if (index < this.filteredFiles().length - 1) {
                          Divider().color(AppTheme.divider(this.isDark)).strokeWidth(1).margin({ left: 60 })
                        }
                      }
                      .width('100%')
                    }
                  }, (item: ShareFile) => `${item.fid}_${item.name}_${item.size}_${this.multiSelect ? (this.isFileSelected(item.fid) ? 'S' : 'U') : 'N'}`)
                }
                .width('100%')
                .layoutWeight(1)
                .scrollBar(BarState.Off)
              }
              .width('100%')
              .layoutWeight(1)
              .backgroundColor(AppTheme.glassBg(this.isDark))
              .borderRadius(18)
              .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
              .shadow({ radius: 14, color: AppTheme.glassShadow(this.isDark), offsetY: 3 })
              .clip(true)
            }
          }
          .width('100%')
          .layoutWeight(1)
          .padding({ left: 24, right: 24, top: 8, bottom: Math.max(16, this.navBarH + 12) })
        }
      }
      .width('100%')
      .height('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(AppTheme.pageBg(this.isDark))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .bindSheet(this.showLogin || this.showNewFolder || this.showRename || this.showWebDav,
      this.sheetBuilder(), {
      height: this.showLogin ? SheetSize.LARGE : SheetSize.MEDIUM,
      showClose: false,
      dragBar: true,
      backgroundColor: AppTheme.cardBg(this.isDark),
      onDisappear: () => {
        this.showLogin = false;
        this.showNewFolder = false;
        this.showRename = false;
        this.showWebDav = false;
      }
    })
  }

  @Builder
  sheetBuilder() {
    if (this.showLogin) {
      LoginSheet({
        platform: this.activePlatform,
        onSaved: (cookie: string) => {
          // 先清 UI 状态，再写 SettingsStore：setCookie 会递增 accountVersion，
          // 由 onAccountVersionChanged 统一刷新登录态与当前目录（只发一轮请求）
          this.showLogin = false;
          this.crumbs = [];
          this.quota = null;
          this.searchKeyword = '';
          SettingsStore.get().setCookie(this.activePlatform, cookie);
        },
        onClose: () => {
          this.showLogin = false;
        }
      })
    } else if (this.showWebDav) {
      this.webDavSheet()
    } else if (this.showNewFolder) {
      this.newFolderSheet()
    } else {
      this.renameSheet()
    }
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

        Row({ space: 6 }) {
          Image(platformLogo(this.activePlatform))
            .width(22)
            .height(22)
            .borderRadius(6)
          Text(platformDisplayName(this.activePlatform))
            .fontSize(Type.title)
            .fontWeight(Weight.strong)
            .fontColor(AppTheme.textPrimary(this.isDark))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .alignItems(VerticalAlign.Center)
        .layoutWeight(1)

        if (this.loggedIn) {
          Button() {
            LineIcon({ name: 'folder_add', iconSize: 18, tone: 'brand' })
          }
          .width(34)
          .height(34)
          .padding(0)
          .backgroundColor(AppTheme.chipBg(this.isDark))
          .borderRadius(10)
          .accessibilityText('新建文件夹')
          .onClick(() => {
            this.folderNameInput = '';
            this.showNewFolder = true;
          })

          Button() {
            LineIcon({ name: 'refresh', iconSize: 16, tone: 'muted' })
          }
          .width(34)
          .height(34)
          .padding(0)
          .backgroundColor(AppTheme.chipBg(this.isDark))
          .borderRadius(10)
          .accessibilityText('刷新目录')
          .onClick(() => {
            this.loadCurrentDir();
          })
        }
      }
      .width('100%')
      .height(HEADER_CONTENT_HEIGHT)
      .padding({ left: 24, right: 24 })
    }
    .width('100%')
  }

  @Builder
  quotaCard() {
    Column({ space: 6 }) {
      Row() {
        Text('存储空间')
          .fontSize(Type.cap)
          .fontColor(AppTheme.textSecondary(this.isDark))
          .layoutWeight(1)
        Text(`${DownloadEngine.formatSize(this.quota?.used ?? 0)} / ${DownloadEngine.formatSize(this.quota?.total ?? 0)}`)
          .fontSize(Type.cap)
          .fontWeight(Weight.medium)
          .fontColor(AppTheme.textPrimary(this.isDark))
      }
      .width('100%')

      Progress({
        value: this.quotaPercent(),
        total: 100,
        type: ProgressType.Linear
      })
        .width('100%')
        .height(5)
        .color(this.quotaPercent() > 90 ? $r('app.color.danger') : AppTheme.brand(this.isDark))
        .backgroundColor(AppTheme.divider(this.isDark))
        .borderRadius(3)
    }
    .width('100%')
    .padding(14)
    .backgroundColor(AppTheme.glassBg(this.isDark))
    .borderRadius(18)
    .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
    .shadow({ radius: 14, color: AppTheme.glassShadow(this.isDark), offsetY: 3 })
  }

  @Builder
  toolbarRow() {
    Column({ space: 8 }) {
      TextInput({ text: this.searchKeyword, placeholder: '搜索当前目录文件' })
        .height(40)
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(14)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .fontSize(Type.sub)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .placeholderColor(AppTheme.textSecondary(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .padding({ left: 12, right: 12 })
        .onChange((v: string) => {
          this.searchKeyword = v;
        })

      if (this.crumbs.length > 0) {
        Row({ space: 8 }) {
          Button() {
            Row({ space: 4 }) {
              LineIcon({ name: 'back', iconSize: 13, tone: 'brand' })
              Text('上一级')
                .fontSize(Type.cap)
                .fontColor(AppTheme.brand(this.isDark))
            }
          }
          .height(28)
          .padding({ left: 10, right: 12 })
          .backgroundColor(AppTheme.chipBg(this.isDark))
          .borderRadius(14)
          .onClick(() => {
            this.goBackDir();
          })

          Text(this.breadcrumbText())
            .fontSize(Type.cap)
            .fontColor(AppTheme.textSecondary(this.isDark))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
      }
    }
    .width('100%')
  }

  @Builder
  fileSelectMark(fid: string, selected: boolean) {
    Column() {
      if (selected) {
        Column() {
          SymbolGlyph($r('sys.symbol.checkmark'))
            .fontSize(12)
            .fontColor([Color.White])
        }
        .width(20)
        .height(20)
        .justifyContent(FlexAlign.Center)
        .backgroundColor(AppTheme.brand(this.isDark))
        .borderRadius(10)
      } else {
        Column()
          .width(20)
          .height(20)
          .borderRadius(10)
          .border({ width: 1.5, color: AppTheme.textMuted(this.isDark) })
      }
    }
    .width(24)
    .height(24)
    .justifyContent(FlexAlign.Center)
    .onClick(() => {
      if (Date.now() < this.selectGuardUntil) {
        return;
      }
      this.toggleFileSelect(fid);
    })
  }

  @Builder
  multiSelectBar() {
    Row({ space: 8 }) {
      Text(`已选 ${this.selectedIds.length} 项`)
        .fontSize(Type.cap)
        .fontWeight(Weight.medium)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .layoutWeight(1)

      Button(this.allFilesSelected() ? '全不选' : '全选')
        .fontSize(Type.cap)
        .height(30)
        .padding({ left: 10, right: 10 })
        .backgroundColor(AppTheme.chipBg(this.isDark))
        .fontColor(AppTheme.textPrimary(this.isDark))
        .borderRadius(15)
        .onClick(() => {
          this.toggleAllFiles();
        })

      Button('下载')
        .fontSize(Type.cap)
        .height(30)
        .padding({ left: 12, right: 12 })
        .backgroundColor(this.selectedIds.length > 0
          ? AppTheme.buttonBg(this.isDark) : AppTheme.chipBg(this.isDark))
        .fontColor(this.selectedIds.length > 0 ? Color.White : AppTheme.textMuted(this.isDark))
        .borderRadius(15)
        .enabled(this.selectedIds.length > 0)
        .onClick(() => {
          this.downloadSelectedFiles();
        })

      Button('取消')
        .fontSize(Type.cap)
        .height(30)
        .padding({ left: 10, right: 10 })
        .backgroundColor(AppTheme.chipBg(this.isDark))
        .fontColor(AppTheme.textSecondary(this.isDark))
        .borderRadius(15)
        .onClick(() => {
          this.exitMultiSelect();
        })
    }
    .width('100%')
    .padding({ bottom: 2 })
  }

  @Builder
  fileRow(item: ShareFile) {
    Row({ space: 6 }) {
      Column() {
        LineIcon({ name: item.isDir ? 'folder' : FileVisual.nameOf(item.name), iconSize: 18,
          tone: item.isDir ? 'brand' : FileVisual.toneOf(item.name) })
      }
      .width(38)
      .height(38)
      .justifyContent(FlexAlign.Center)
      .backgroundColor(item.isDir ? AppTheme.brandTint(this.isDark) : AppTheme.chipBg(this.isDark))
      .borderRadius(10)

      Column({ space: 2 }) {
        Text(item.name)
          .fontSize(Type.body)
          .fontWeight(Weight.medium)
          .fontColor(AppTheme.textPrimary(this.isDark))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(item.isDir ? '文件夹' : DownloadEngine.formatSize(item.size))
          .fontSize(Type.cap)
          .fontColor(AppTheme.textSecondary(this.isDark))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      .onClick(() => {
        if (Date.now() < this.selectGuardUntil) {
          return;
        }
        if (this.multiSelect) {
          this.toggleFileSelect(item.fid);
          return;
        }
        if (item.isDir) {
          this.openDir(item);
        }
      })

      // 多选模式：文件和文件夹都显示选择器；普通模式保留下载/编辑/删除按钮
      if (this.multiSelect) {
        this.fileSelectMark(item.fid, this.isFileSelected(item.fid))
      } else {
        Button() {
          LineIcon({ name: 'download', iconSize: 16, tone: 'brand' })
        }
        .width(30)
        .height(30)
        .padding(0)
        // 下载与重命名/删除统一为无背景图标按钮，避免只有下载按钮带底色
        .backgroundColor(Color.Transparent)
        .borderRadius(9)
        .accessibilityText(item.isDir ? '下载文件夹' : '下载文件')
        .onClick(() => {
          if (item.isDir) {
            this.downloadPersonalFolder(item);
          } else {
            this.downloadPersonalFile(item);
          }
        })

        Button() {
          LineIcon({ name: 'edit', iconSize: 15, tone: 'muted' })
        }
        .width(30)
        .height(30)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .borderRadius(9)
        .accessibilityText('重命名')
        .onClick(() => {
          this.renameTarget = item;
          this.renameInput = item.name;
          this.showRename = true;
        })

        Button() {
          LineIcon({ name: 'trash', iconSize: 15, tone: 'danger' })
        }
        .width(30)
        .height(30)
        .padding(0)
        .backgroundColor(Color.Transparent)
        .borderRadius(9)
        .accessibilityText('删除')
        .onClick(() => {
          this.confirmDelete(item);
        })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 8, top: 12, bottom: 12 })
    .gesture(
      LongPressGesture({ repeat: false })
        .onAction(() => {
          this.selectGuardUntil = Date.now() + 350;
          if (!this.multiSelect) {
            this.enterMultiSelect(item.fid);
          } else {
            this.toggleFileSelect(item.fid);
          }
        })
    )
  }

  @Builder
  notLoggedInState() {
    Column({ space: 14 }) {
      Image(platformLogo(this.activePlatform))
        .width(56)
        .height(56)
        .borderRadius(14)
      Text(`尚未登录${platformDisplayName(this.activePlatform)}`)
        .fontSize(Type.head)
        .fontWeight(Weight.strong)
        .fontColor(AppTheme.textPrimary(this.isDark))
      Text('登录后即可浏览个人文件、新建文件夹或高速下载')
        .fontSize(Type.sub)
        .fontColor(AppTheme.textSecondary(this.isDark))
        .textAlign(TextAlign.Center)
        .padding({ left: 32, right: 32 })
      Button(this.activePlatform === SharePlatform.WEBDAV
        ? '配置 WebDAV 服务器' : `登录${platformDisplayName(this.activePlatform)}`)
        .fontSize(Type.body)
        .fontWeight(Weight.medium)
        .height(40)
        .padding({ left: 22, right: 22 })
        .backgroundColor(AppTheme.buttonBg(this.isDark))
        .fontColor(Color.White)
        .borderRadius(20)
        .onClick(() => {
          if (this.activePlatform === SharePlatform.WEBDAV) {
            const cfg = WebDavApi.parseConfig(SettingsStore.get().getCookie(SharePlatform.WEBDAV));
            this.davUrl = cfg?.url ?? '';
            this.davUser = cfg?.user ?? '';
            this.davPass = cfg?.pass ?? '';
            this.showWebDav = true;
          } else {
            this.showLogin = true;
          }
        })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  webDavSheet() {
    Column({ space: 12 }) {
      Text('连接 WebDAV 服务器')
        .fontSize(Type.head)
        .fontWeight(Weight.strong)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')
      TextInput({ text: this.davUrl, placeholder: '服务器地址，如 https://pan.example.com/dav' })
        .height(42)
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .placeholderColor(AppTheme.textMuted(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .fontSize(Type.sub)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .onChange((v: string) => {
          this.davUrl = v;
        })
      TextInput({ text: this.davUser, placeholder: '用户名（可选）' })
        .height(42)
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .placeholderColor(AppTheme.textMuted(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .fontSize(Type.sub)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .onChange((v: string) => {
          this.davUser = v;
        })
      TextInput({ text: this.davPass, placeholder: '密码（可选）' })
        .height(42)
        .type(InputType.Password)
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .placeholderColor(AppTheme.textMuted(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .fontSize(Type.sub)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .onChange((v: string) => {
          this.davPass = v;
        })
      Button('保存并连接')
        .fontSize(Type.body)
        .fontWeight(Weight.medium)
        .width('100%')
        .height(42)
        .enabled(this.davUrl.trim().length > 0)
        .backgroundColor(AppTheme.buttonBg(this.isDark))
        .fontColor(Color.White)
        .borderRadius(12)
        .onClick(() => {
          const safeUrl = this.davUrl.trim().replace(/\\/g, '\\\\').replace(/"/g, '\\"');
          const safeUser = this.davUser.trim().replace(/\\/g, '\\\\').replace(/"/g, '\\"');
          const safePass = this.davPass.replace(/\\/g, '\\\\').replace(/"/g, '\\"');
          const json = `{"url":"${safeUrl}","user":"${safeUser}","pass":"${safePass}"}`;
          SettingsStore.get().setCookie(SharePlatform.WEBDAV, json);
          this.showWebDav = false;
          this.crumbs = [];
          this.loadCurrentDir();
        })
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 18, bottom: Math.max(24, this.navBarH + 12) })
  }

  @Builder
  newFolderSheet() {
    Column({ space: 14 }) {
      Text('新建文件夹')
        .fontSize(Type.head)
        .fontWeight(Weight.strong)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')
      TextInput({ text: this.folderNameInput, placeholder: '输入文件夹名称' })
        .height(42)
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .placeholderColor(AppTheme.textMuted(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .fontSize(Type.body)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .onChange((v: string) => {
          this.folderNameInput = v;
        })
      Button(this.submitting ? '创建中…' : '创建')
        .fontSize(Type.body)
        .fontWeight(Weight.medium)
        .width('100%')
        .height(42)
        .enabled(!this.submitting && this.folderNameInput.trim().length > 0)
        .backgroundColor(AppTheme.buttonBg(this.isDark))
        .fontColor(Color.White)
        .borderRadius(12)
        .onClick(() => {
          this.doCreateFolder();
        })
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 18, bottom: Math.max(24, this.navBarH + 12) })
  }

  @Builder
  renameSheet() {
    Column({ space: 14 }) {
      Text('重命名')
        .fontSize(Type.head)
        .fontWeight(Weight.strong)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .width('100%')
      TextInput({ text: this.renameInput, placeholder: '输入新名称' })
        .height(42)
        .backgroundColor(AppTheme.inputBg(this.isDark))
        .borderRadius(12)
        .border({ width: 1, color: AppTheme.glassBorder(this.isDark) })
        .placeholderColor(AppTheme.textMuted(this.isDark))
        .placeholderFont({ size: Type.sub, weight: Weight.normal })
        .fontSize(Type.body)
        .fontColor(AppTheme.textPrimary(this.isDark))
        .onChange((v: string) => {
          this.renameInput = v;
        })
      Button(this.submitting ? '提交中…' : '确定')
        .fontSize(Type.body)
        .fontWeight(Weight.medium)
        .width('100%')
        .height(42)
        .enabled(!this.submitting && this.renameInput.trim().length > 0)
        .backgroundColor(AppTheme.buttonBg(this.isDark))
        .fontColor(Color.White)
        .borderRadius(12)
        .onClick(() => {
          this.doRename();
        })
    }
    .width('100%')
    .padding({ left: 24, right: 24, top: 18, bottom: Math.max(24, this.navBarH + 12) })
  }

  // ---------- 逻辑 ----------

  /**
   * 登录/退出/换号后 accountVersion 会递增（SettingsStore.setCookie 内已自增）。
   * 这里必须把登录态落到 @State 上：ArkUI V1 的 if 分支只跟踪状态变量，
   * 直接读 SettingsStore 的 isLoggedIn() 不会让页面从「未登录」切到文件列表。
   */
  onAccountVersionChanged(): void {
    const logged: boolean = SettingsStore.get().getCookie(this.activePlatform).length > 0;
    if (!logged) {
      this.loadSeq++;
      this.loggedIn = false;
      this.files = [];
      this.crumbs = [];
      this.quota = null;
      this.searchKeyword = '';
      this.loading = false;
      this.errorMsg = '';
      return;
    }
    // 登录/换号后从根目录重新加载，避免保留旧账号的面包屑与配额
    this.crumbs = [];
    this.quota = null;
    this.searchKeyword = '';
    this.loadCurrentDir();
  }

  /** 从其他页面返回时兜底同步一次登录态（账号可能在那里登录或退出） */
  onPageShow(): void {
    const logged: boolean = SettingsStore.get().getCookie(this.activePlatform).length > 0;
    if (logged !== this.loggedIn) {
      this.onAccountVersionChanged();
    }
  }

  private currentDirId(): string {
    return this.crumbs.length > 0 ? this.crumbs[this.crumbs.length - 1].id : '';
  }

  private breadcrumbText(): string {
    const parts: string[] = ['根目录'];
    for (let i = 0; i < this.crumbs.length; i++) {
      parts.push(this.crumbs[i].name);
    }
    return parts.join(' / ');
  }

  private filteredFiles(): ShareFile[] {
    const kw = this.searchKeyword.trim().toLowerCase();
    if (kw.length === 0) {
      return this.files;
    }
    return this.files.filter((f) => f.name.toLowerCase().indexOf(kw) >= 0);
  }

  private quotaPercent(): number {
    if (this.quota === null || this.quota.total <= 0) {
      return 0;
    }
    return Math.min(100, Math.max(0, Math.round(this.quota.used / this.quota.total * 100)));
  }

  private isFileSelected(fid: string): boolean {
    return this.selectedIds.indexOf(fid) >= 0;
  }

  private enterMultiSelect(fid: string): void {
    this.selectedIds = [fid];
    this.multiSelect = true;
  }

  private toggleFileSelect(fid: string): void {
    const idx: number = this.selectedIds.indexOf(fid);
    if (idx >= 0) {
      const next: string[] = this.selectedIds.slice(0);
      next.splice(idx, 1);
      this.selectedIds = next;
    } else {
      this.selectedIds = this.selectedIds.concat([fid]);
    }
  }

  private exitMultiSelect(): void {
    this.multiSelect = false;
    this.selectedIds = [];
  }

  private selectableFiles(): ShareFile[] {
    return this.filteredFiles();
  }

  private allFilesSelected(): boolean {
    const all: ShareFile[] = this.selectableFiles();
    if (all.length === 0) {
      return false;
    }
    for (let i: number = 0; i < all.length; i++) {
      if (!this.isFileSelected(all[i].fid)) {
        return false;
      }
    }
    return true;
  }

  private toggleAllFiles(): void {
    const all: ShareFile[] = this.selectableFiles();
    if (all.length === 0) {
      return;
    }
    if (this.allFilesSelected()) {
      this.selectedIds = [];
      return;
    }
    const ids: string[] = [];
    for (let i: number = 0; i < all.length; i++) {
      ids.push(all[i].fid);
    }
    this.selectedIds = ids;
  }

  /** 递归展开个人云盘文件夹，收集普通文件 */
  private async collectPersonalFolder(api: PersonalDriveApi, dirId: string, depth: number,
    out: ShareFile[], seen: Map<string, boolean>): Promise<void> {
    if (depth > 20) {
      return;
    }
    const key: string = dirId.length > 0 ? dirId : 'root';
    if (seen.has(key)) {
      return;
    }
    seen.set(key, true);
    const cookie: string = SettingsStore.get().getCookie(this.activePlatform);
    const children: ShareFile[] = await api.listPersonalDir(dirId, cookie);
    for (let i: number = 0; i < children.length; i++) {
      const child: ShareFile = children[i];
      if (child.isDir) {
        await this.collectPersonalFolder(api, child.fid, depth + 1, out, seen);
      } else {
        out.push(child);
      }
    }
  }

  private async flattenPersonalItems(api: PersonalDriveApi, items: ShareFile[]): Promise<ShareFile[]> {
    const out: ShareFile[] = [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    for (let i: number = 0; i < items.length; i++) {
      const item: ShareFile = items[i];
      if (item.isDir) {
        await this.collectPersonalFolder(api, item.fid, 1, out, seen);
      } else {
        out.push(item);
      }
    }
    return out;
  }

  private async enqueuePersonalFiles(api: PersonalDriveApi, targets: ShareFile[]): Promise<void> {
    const cookie: string = SettingsStore.get().getCookie(this.activePlatform);
    promptAction.showToast({ message: `正在获取 ${targets.length} 个文件直链…` });
    let ok: number = 0;
    let failed: number = 0;
    for (let i: number = 0; i < targets.length; i++) {
      const item: ShareFile = targets[i];
      try {
        const entry = await api.getPersonalDownloadUrl(item.fid, cookie);
        if (entry.size <= 0 && item.size > 0) {
          entry.size = item.size;
        }
        const task = DownloadEngine.get().create(entry, item.name);
        DownloadEngine.get().start(task.id);
        ok++;
      } catch (e) {
        failed++;
      }
    }
    promptAction.showToast({
      message: failed === 0 ? `已加入下载队列 ${ok} 项` : `已加入 ${ok} 项，失败 ${failed} 项`
    });
  }

  private async downloadPersonalFolder(item: ShareFile): Promise<void> {
    const api = PersonalDriveRegistry.apiFor(this.activePlatform);
    if (api === null) {
      return;
    }
    promptAction.showToast({ message: `正在展开文件夹 ${item.name}…` });
    try {
      const targets: ShareFile[] = await this.flattenPersonalItems(api, [item]);
      if (targets.length === 0) {
        promptAction.showToast({ message: '文件夹内没有可下载的文件' });
        return;
      }
      await this.enqueuePersonalFiles(api, targets);
    } catch (e) {
      promptAction.showToast({ message: `读取文件夹失败：${(e as Error).message}` });
    }
  }

  private async downloadSelectedFiles(): Promise<void> {
    const api = PersonalDriveRegistry.apiFor(this.activePlatform);
    if (api === null || this.selectedIds.length === 0) {
      return;
    }
    const selected: ShareFile[] = [];
    for (let i: number = 0; i < this.files.length; i++) {
      const f: ShareFile = this.files[i];
      if (this.isFileSelected(f.fid)) {
        selected.push(f);
      }
    }
    if (selected.length === 0) {
      return;
    }
    this.exitMultiSelect();
    promptAction.showToast({ message: '正在展开所选文件夹…' });
    try {
      const targets: ShareFile[] = await this.flattenPersonalItems(api, selected);
      if (targets.length === 0) {
        promptAction.showToast({ message: '所选内容里没有可下载的文件' });
        return;
      }
      await this.enqueuePersonalFiles(api, targets);
    } catch (e) {
      promptAction.showToast({ message: `读取文件夹失败：${(e as Error).message}` });
    }
  }

  private async loadCurrentDir(): Promise<void> {
    this.multiSelect = false;
    this.selectedIds = [];
    const logged: boolean = SettingsStore.get().getCookie(this.activePlatform).length > 0;
    this.loggedIn = logged;
    if (!logged) {
      this.loadSeq++;
      this.files = [];
      this.loading = false;
      this.errorMsg = '';
      return;
    }
    const seq: number = ++this.loadSeq;
    const platform: SharePlatform = this.activePlatform;
    const dirId: string = this.currentDirId();
    const api = PersonalDriveRegistry.apiFor(platform);
    if (api === null) {
      this.loading = false;
      return;
    }
    const cookie = SettingsStore.get().getCookie(platform);
    this.loading = true;
    this.errorMsg = '';
    try {
      if (this.quota === null) {
        api.getQuota(cookie).then((q) => {
          // 切平台/切目录后旧配额回写丢弃（否则新平台短暂显示旧平台容量）
          if (seq === this.loadSeq) {
            this.quota = q;
          }
        }).catch(() => {
        });
      }
      const loaded: ShareFile[] = await api.listPersonalDir(dirId, cookie);
      if (seq !== this.loadSeq) {
        return;
      }
      this.files = loaded;
    } catch (e) {
      if (seq !== this.loadSeq) {
        return;
      }
      const err = e as Error;
      this.errorMsg = err.message;
      Log.err('加载个人云盘失败', err);
    } finally {
      if (seq === this.loadSeq) {
        this.loading = false;
      }
    }
  }

  private openDir(dir: ShareFile): void {
    this.crumbs.push(new DriveCrumb(dir.fid, dir.name));
    this.searchKeyword = '';
    this.loadCurrentDir();
  }

  private goBackDir(): void {
    if (this.crumbs.length > 0) {
      this.crumbs.pop();
      this.searchKeyword = '';
      this.loadCurrentDir();
    }
  }

  private async downloadPersonalFile(item: ShareFile): Promise<void> {
    const api = PersonalDriveRegistry.apiFor(this.activePlatform);
    if (api === null) {
      return;
    }
    const cookie = SettingsStore.get().getCookie(this.activePlatform);
    try {
      promptAction.showToast({ message: '正在获取直链…' });
      const entry = await api.getPersonalDownloadUrl(item.fid, cookie);
      if (entry.size <= 0 && item.size > 0) {
        entry.size = item.size;
      }
      const task = DownloadEngine.get().create(entry, item.name);
      DownloadEngine.get().start(task.id);
      promptAction.showToast({ message: `已开始下载：${item.name}` });
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `下载失败：${err.message}` });
    }
  }

  private async doCreateFolder(): Promise<void> {
    const name = this.folderNameInput.trim();
    if (name.length === 0 || this.submitting) {
      return;
    }
    const api = PersonalDriveRegistry.apiFor(this.activePlatform);
    if (api === null) {
      return;
    }
    this.submitting = true;
    try {
      await api.createPersonalFolder(this.currentDirId(), name, SettingsStore.get().getCookie(this.activePlatform));
      this.showNewFolder = false;
      promptAction.showToast({ message: '文件夹已创建' });
      this.loadCurrentDir();
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `创建失败：${err.message}` });
    } finally {
      this.submitting = false;
    }
  }

  private async doRename(): Promise<void> {
    const name = this.renameInput.trim();
    if (name.length === 0 || this.renameTarget === null || this.submitting) {
      return;
    }
    const api = PersonalDriveRegistry.apiFor(this.activePlatform);
    if (api === null) {
      return;
    }
    this.submitting = true;
    try {
      await api.renamePersonalFile(this.renameTarget.fid, name, SettingsStore.get().getCookie(this.activePlatform));
      this.showRename = false;
      promptAction.showToast({ message: '重命名成功' });
      this.loadCurrentDir();
    } catch (e) {
      const err = e as Error;
      promptAction.showToast({ message: `重命名失败：${err.message}` });
    } finally {
      this.submitting = false;
    }
  }

  private confirmDelete(item: ShareFile): void {
    promptAction.showDialog({
      title: '删除云盘文件',
      message: `确定要删除「${item.name}」吗？`,
      buttons: [
        { text: '取消', color: AppTheme.textSecondary(this.isDark) },
        { text: '删除', color: $r('app.color.danger') }
      ]
    }).then(async (res) => {
      if (res.index !== 1) {
        return;
      }
      const api = PersonalDriveRegistry.apiFor(this.activePlatform);
      if (api === null) {
        return;
      }
      try {
        await api.deletePersonalFileById(item.fid, SettingsStore.get().getCookie(this.activePlatform));
        promptAction.showToast({ message: '已删除' });
        this.loadCurrentDir();
      } catch (e) {
        const err = e as Error;
        promptAction.showToast({ message: `删除失败：${err.message}` });
      }
    }).catch(() => {
    });
  }

}
