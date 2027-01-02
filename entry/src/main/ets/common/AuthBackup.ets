/*
 * YunX (云析) 鸿蒙版 - 认证备份导入导出
 * Copyright (C) 2026 CYQawa  (AGPL-3.0)
 *
 * 对齐 Android 端 AuthBackupManager 的使用场景：把已登录网盘与视频平台的
 * Cookie / 令牌打包成 JSON，再由 AuthCrypto 加密成 `.yunx` 文件，便于换机恢复。
 * - 导出只包含当前已登录（凭据非空）的平台；
 * - 导入只覆盖备份里出现的平台，不清理其他平台，避免误删本机登录状态；
 * - JSON 字段同时兼容 Android 端常见的 cookie / accessToken 等命名。
 */

import { SettingsStore } from './SettingsStore';
import { PlatformRegistry } from '../platform/PlatformRegistry';
import { SharePlatform } from '../model/Platform';
import { VideoPlatform } from '../platform/NetdiskApi';

interface BackupAccount {
  platform: string;
  cookie?: string;
  accessToken?: string;
  refreshToken?: string;
  deviceId?: string;
  captchaToken?: string;
  authType?: string;
  appToken?: string;
  authorization?: string;
  deviceSign?: string;
  uuid?: string;
  browserId?: string;
}

interface TianyiStoredCredential {
  cookie?: string;
  browserId?: string;
}

interface BackupRoot {
  app: string;
  version: number;
  exportedAt: number;
  accounts: BackupAccount[];
}

export class AuthBackupResult {
  netdisk: number = 0;
  video: number = 0;
  skipped: number = 0;

  total(): number {
    return this.netdisk + this.video;
  }
}

export class AuthBackup {
  static readonly APP_TAG: string = 'yunx_auth_backup';
  static readonly VERSION: number = 1;

  /** 当前已登录平台总数（网盘 + 视频），排除空凭据 */
  static countLoggedIn(): number {
    const store: SettingsStore = SettingsStore.get();
    let count: number = 0;
    const netdisks: SharePlatform[] = AuthBackup.netdiskPlatforms();
    for (let i: number = 0; i < netdisks.length; i++) {
      if (store.getCookie(netdisks[i]).trim().length > 0) {
        count++;
      }
    }
    const videos: VideoPlatform[] = AuthBackup.videoPlatforms();
    for (let i: number = 0; i < videos.length; i++) {
      if (store.getVideoCookie(videos[i]).trim().length > 0) {
        count++;
      }
    }
    return count;
  }

  /** 生成明文备份 JSON；调用方负责加密后再写入文件 */
  static exportJson(): string {
    const store: SettingsStore = SettingsStore.get();
    const accounts: BackupAccount[] = [];
    const netdisks: SharePlatform[] = AuthBackup.netdiskPlatforms();
    for (let i: number = 0; i < netdisks.length; i++) {
      const platform: SharePlatform = netdisks[i];
      const cookie: string = store.getCookie(platform);
      if (cookie.trim().length === 0) {
        continue;
      }
      accounts.push(AuthBackup.netdiskAccount(platform, cookie));
    }
    const videos: VideoPlatform[] = AuthBackup.videoPlatforms();
    for (let i: number = 0; i < videos.length; i++) {
      const platform: VideoPlatform = videos[i];
      const cookie: string = store.getVideoCookie(platform);
      if (cookie.trim().length === 0) {
        continue;
      }
      const item: BackupAccount = {
        // Android 端 VideoPlatform 枚举名是大写（video:BILIBILI），云端备份按该名称恢复
        platform: `video:${AuthBackup.videoBackupName(platform)}`,
        cookie: cookie
      };
      accounts.push(item);
    }
    const root: BackupRoot = {
      app: AuthBackup.APP_TAG,
      version: AuthBackup.VERSION,
      exportedAt: Date.now(),
      accounts: accounts
    };
    return JSON.stringify(root);
  }

  /** 解析并恢复明文备份 JSON；返回成功恢复的平台数量 */
  static importJson(plain: string): AuthBackupResult {
    let root: BackupRoot;
    try {
      root = JSON.parse(plain) as BackupRoot;
    } catch (e) {
      throw new Error('备份内容不是有效的 JSON');
    }
    if (root === undefined || root === null || root.app !== AuthBackup.APP_TAG) {
      throw new Error('不是云析认证备份文件');
    }
    const accounts: BackupAccount[] = root.accounts;
    if (accounts === undefined || accounts === null) {
      throw new Error('备份文件缺少账号列表');
    }
    const store: SettingsStore = SettingsStore.get();
    const result: AuthBackupResult = new AuthBackupResult();
    let changed: boolean = false;
    for (let i: number = 0; i < accounts.length; i++) {
      const item: BackupAccount = accounts[i];
      const platformName: string = AuthBackup.textOf(item.platform);
      const credential: string = AuthBackup.credentialOf(item, platformName);
      if (platformName.length === 0 || credential.length === 0) {
        result.skipped++;
        continue;
      }
      if (platformName.toLowerCase().startsWith('video:')) {
        const video: VideoPlatform | null =
          AuthBackup.findVideo(platformName.substring('video:'.length));
        if (video === null) {
          result.skipped++;
          continue;
        }
        store.updateVideoCookieQuiet(video, credential);
        result.video++;
        changed = true;
      } else {
        const netdisk: SharePlatform | null = AuthBackup.findNetdisk(platformName);
        if (netdisk === null) {
          result.skipped++;
          continue;
        }
        store.updateCookieQuiet(netdisk, credential);
        result.netdisk++;
        changed = true;
      }
    }
    if (changed) {
      store.bumpAccountVersion();
    }
    return result;
  }

  private static netdiskAccount(platform: SharePlatform, cookie: string): BackupAccount {
    const item: BackupAccount = { platform: `${platform}`, cookie: cookie };
    // 附加 Android 端字段，方便把备份文件迁到 Android 版；Harmony 端仍优先使用 cookie 原串。
    if (platform === SharePlatform.XUNLEI) {
      const parts: string[] = cookie.split('|x|');
      item.accessToken = parts.length > 0 ? parts[0] : cookie;
      item.deviceId = parts.length > 1 ? parts[1] : '';
      item.captchaToken = parts.length > 2 ? parts[2] : '';
      item.refreshToken = parts.length > 3 ? parts[3] : '';
      // Android 端网页登录通道标记：缺失会被误当成 App 通道，刷新 token 必失败
      item.authType = 'webToken';
    } else if (platform === SharePlatform.PAN123) {
      const prefix: string = 'authorToken=';
      item.accessToken = cookie.startsWith(prefix) ? cookie.substring(prefix.length) : cookie;
    } else if (platform === SharePlatform.GUANGYA) {
      item.accessToken = cookie;
    } else if (platform === SharePlatform.ILANZOU) {
      item.appToken = cookie;
    } else if (platform === SharePlatform.C139) {
      const auth: string = AuthBackup.cookieValue(cookie, 'authorization');
      if (auth.length > 0) {
        item.authorization = auth;
      }
    } else if (platform === SharePlatform.TIANYI) {
      // 鸿蒙端把天翼 Cookie 与 Browser-Id 打包成 JSON 存；备份时拆成平铺字段便于恢复
      const rawCookie: string = cookie.trim();
      if (rawCookie.startsWith('{')) {
        try {
          const stored: TianyiStoredCredential =
            JSON.parse(rawCookie) as TianyiStoredCredential;
          const realCookie: string = AuthBackup.textOf(stored.cookie);
          const browserId: string = AuthBackup.textOf(stored.browserId);
          if (realCookie.length > 0) {
            item.cookie = realCookie;
          }
          if (browserId.length > 0) {
            item.browserId = browserId;
          }
        } catch (e) {
        }
      }
    }
    return item;
  }

  private static cookieValue(cookie: string, key: string): string {
    const prefix: string = `${key}=`;
    const parts: string[] = cookie.split(';');
    for (let i: number = 0; i < parts.length; i++) {
      const kv: string = parts[i].trim();
      if (kv.startsWith(prefix)) {
        const value: string = kv.substring(prefix.length).trim();
        if (value.length > 0) {
          return value;
        }
      }
    }
    return '';
  }

  private static videoBackupName(platform: VideoPlatform): string {
    switch (platform) {
      case VideoPlatform.DOUYIN:
        return 'DOUYIN';
      case VideoPlatform.KUAISHOU:
        return 'KUAISHOU';
      case VideoPlatform.WEIBO:
        return 'WEIBO';
      case VideoPlatform.ACFUN:
        return 'ACFUN';
      case VideoPlatform.BILIBILI:
        return 'BILIBILI';
      case VideoPlatform.XHS:
        return 'XHS';
      case VideoPlatform.PIXIV:
        return 'PIXIV';
      default:
        return `${platform}`.toUpperCase();
    }
  }

  private static credentialOf(item: BackupAccount, platformName: string): string {
    const key: string = platformName.toLowerCase();
    let cookie: string = AuthBackup.textOf(item.cookie);
    if (key === 'c139') {
      const auth: string = AuthBackup.textOf(item.authorization);
      if (cookie.length > 0 && auth.length > 0 && cookie.indexOf('authorization=') < 0) {
        cookie = `${cookie}; authorization=${auth}`;
      }
      return cookie;
    }
    if (key === 'tianyi') {
      const browserId: string = AuthBackup.textOf(item.browserId);
      if (cookie.length > 0 && browserId.length > 0) {
        const packed: TianyiStoredCredential = { cookie: cookie, browserId: browserId };
        return JSON.stringify(packed);
      }
      return cookie;
    }
    if (cookie.length > 0) {
      return cookie;
    }
    if (key === 'xunlei') {
      const token: string = AuthBackup.textOf(item.accessToken);
      if (token.length > 0) {
        return `${token}|x|${AuthBackup.textOf(item.deviceId)}|x|` +
          `${AuthBackup.textOf(item.captchaToken)}|x|${AuthBackup.textOf(item.refreshToken)}`;
      }
    }
    if (key === 'pan123') {
      const token: string = AuthBackup.textOf(item.accessToken);
      if (token.length > 0) {
        return `authorToken=${token}`;
      }
    }
    if (key === 'guangya' || key === 'ilanzou') {
      const token: string = AuthBackup.textOf(item.accessToken).length > 0
        ? AuthBackup.textOf(item.accessToken) : AuthBackup.textOf(item.appToken);
      if (token.length > 0) {
        return token;
      }
    }
    return '';
  }

  private static findNetdisk(name: string): SharePlatform | null {
    const target: string = name.trim().toLowerCase();
    const list: SharePlatform[] = AuthBackup.netdiskPlatforms();
    for (let i: number = 0; i < list.length; i++) {
      if (`${list[i]}`.toLowerCase() === target) {
        return list[i];
      }
    }
    return null;
  }

  private static findVideo(name: string): VideoPlatform | null {
    const target: string = name.trim().toLowerCase();
    const list: VideoPlatform[] = AuthBackup.videoPlatforms();
    for (let i: number = 0; i < list.length; i++) {
      if (`${list[i]}`.toLowerCase() === target) {
        return list[i];
      }
    }
    return null;
  }

  private static netdiskPlatforms(): SharePlatform[] {
    const list: SharePlatform[] = PlatformRegistry.allPlatforms();
    // WebDAV 不在分享平台列表里，但它的服务器配置也算登录配置，一并备份。
    if (list.indexOf(SharePlatform.WEBDAV) < 0) {
      list.push(SharePlatform.WEBDAV);
    }
    return list;
  }

  private static videoPlatforms(): VideoPlatform[] {
    return [
      VideoPlatform.DOUYIN,
      VideoPlatform.KUAISHOU,
      VideoPlatform.WEIBO,
      VideoPlatform.ACFUN,
      VideoPlatform.BILIBILI,
      VideoPlatform.XHS,
      VideoPlatform.PIXIV
    ];
  }

  private static textOf(value: string | undefined): string {
    if (typeof value !== 'string') {
      return '';
    }
    return value.trim();
  }
}
