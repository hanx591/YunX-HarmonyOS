/*
 * YunX (云析) 鸿蒙版 - 认证备份加解密
 * Copyright (C) 2026 CYQawa  (AGPL-3.0)
 *
 * 对齐 Android 端 AuthCrypto：
 * - 密钥：PBKDF2-HMAC-SHA256（16 字节随机盐，V2 迭代 210000 次，生成 256 位密钥）；
 * - 加密：AES-256-GCM（12 字节随机 IV，128 位认证标签）；
 * - 文件格式：Base64(魔数 + salt(16) + iv(12) + ciphertext + tag(16))。
 * 魔数 YUNX_AUTH_V2 / YUNX_AUTH_V1 与 Android 端相同，兼容旧版 10000 次迭代备份。
 * 密码错误或文件被篡改会在 GCM 校验阶段失败，由调用方提示重新输入。
 */

import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { utf8Decode, utf8Encode } from './Utf8';

export class AuthCrypto {
  private static readonly MAGIC_V1: string = 'YUNX_AUTH_V1';
  private static readonly MAGIC_V2: string = 'YUNX_AUTH_V2';
  private static readonly ITERATIONS_V1: number = 10000;
  private static readonly ITERATIONS_V2: number = 210000;
  private static readonly KEY_SIZE: number = 32;
  private static readonly SALT_SIZE: number = 16;
  private static readonly IV_SIZE: number = 12;
  private static readonly TAG_SIZE: number = 16;

  /** 加密认证备份 JSON，返回包含魔数的 Base64 密文 */
  static async encrypt(plain: string, password: string): Promise<string> {
    if (password.length < 8) {
      throw new Error('备份口令至少 8 位');
    }
    const salt: Uint8Array = AuthCrypto.randomBytes(AuthCrypto.SALT_SIZE);
    const iv: Uint8Array = AuthCrypto.randomBytes(AuthCrypto.IV_SIZE);
    const key: Uint8Array = await AuthCrypto.deriveKey(password, salt, AuthCrypto.ITERATIONS_V2);
    const symKey: cryptoFramework.SymKey = await cryptoFramework.createSymKeyGenerator('AES256')
      .convertKey({ data: key });
    const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM');
    const params: cryptoFramework.GcmParamsSpec = {
      algName: 'GcmParamsSpec',
      iv: { data: iv },
      aad: { data: new Uint8Array(0) },
      authTag: { data: new Uint8Array(AuthCrypto.TAG_SIZE) }
    };
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, symKey, params);
    const plainBytes: Uint8Array = utf8Encode(plain);
    const encrypted: cryptoFramework.DataBlob = await cipher.update({ data: plainBytes });
    const tag: cryptoFramework.DataBlob = await cipher.doFinal(null);

    const magic: Uint8Array = utf8Encode(AuthCrypto.MAGIC_V2);
    const cipherBytes: Uint8Array = encrypted.data;
    const tagBytes: Uint8Array = tag.data;
    const payload: Uint8Array = new Uint8Array(
      magic.length + salt.length + iv.length + cipherBytes.length + tagBytes.length);
    let offset: number = 0;
    payload.set(magic, offset);
    offset += magic.length;
    payload.set(salt, offset);
    offset += salt.length;
    payload.set(iv, offset);
    offset += iv.length;
    payload.set(cipherBytes, offset);
    offset += cipherBytes.length;
    payload.set(tagBytes, offset);
    return new util.Base64Helper().encodeToStringSync(payload);
  }

  /** 解密 Base64 密文；口令错误或数据损坏抛出异常 */
  static async decrypt(data: string, password: string): Promise<string> {
    let payload: Uint8Array;
    try {
      payload = new util.Base64Helper().decodeSync(data.trim(), util.Type.BASIC);
    } catch (e) {
      throw new Error('备份文件格式不正确');
    }
    const magicV2: Uint8Array = utf8Encode(AuthCrypto.MAGIC_V2);
    const magicV1: Uint8Array = utf8Encode(AuthCrypto.MAGIC_V1);
    let magic: Uint8Array;
    let iterations: number;
    if (AuthCrypto.startsWith(payload, magicV2)) {
      magic = magicV2;
      iterations = AuthCrypto.ITERATIONS_V2;
    } else if (AuthCrypto.startsWith(payload, magicV1)) {
      magic = magicV1;
      iterations = AuthCrypto.ITERATIONS_V1;
    } else {
      throw new Error('不是云析认证备份文件');
    }
    const headerSize: number = magic.length + AuthCrypto.SALT_SIZE + AuthCrypto.IV_SIZE;
    if (payload.length < headerSize + AuthCrypto.TAG_SIZE) {
      throw new Error('备份文件已损坏');
    }
    const salt: Uint8Array = payload.slice(magic.length, magic.length + AuthCrypto.SALT_SIZE);
    const iv: Uint8Array = payload.slice(magic.length + AuthCrypto.SALT_SIZE, headerSize);
    const body: Uint8Array = payload.slice(headerSize);
    const cipherBytes: Uint8Array = body.slice(0, body.length - AuthCrypto.TAG_SIZE);
    const tagBytes: Uint8Array = body.slice(body.length - AuthCrypto.TAG_SIZE);

    try {
      const key: Uint8Array = await AuthCrypto.deriveKey(password, salt, iterations);
      const symKey: cryptoFramework.SymKey = await cryptoFramework.createSymKeyGenerator('AES256')
        .convertKey({ data: key });
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES256|GCM');
      const params: cryptoFramework.GcmParamsSpec = {
        algName: 'GcmParamsSpec',
        iv: { data: iv },
        aad: { data: new Uint8Array(0) },
        authTag: { data: tagBytes }
      };
      await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, symKey, params);
      const decrypted: cryptoFramework.DataBlob = await cipher.update({ data: cipherBytes });
      // GCM 解密时 doFinal(null) 只校验并消费 authTag，返回值按文档为 null
      const tail: cryptoFramework.DataBlob | null = await cipher.doFinal(null) as cryptoFramework.DataBlob | null;
      const tailBytes: Uint8Array = tail === null || tail === undefined
        ? new Uint8Array(0) : tail.data;
      const plainBytes: Uint8Array = AuthCrypto.concat(decrypted.data, tailBytes);
      return utf8Decode(plainBytes);
    } catch (e) {
      throw new Error('口令错误或备份文件已损坏');
    }
  }

  /** 通过魔数判断内容是否为加密备份 */
  static isEncrypted(data: string): boolean {
    try {
      const payload: Uint8Array = new util.Base64Helper().decodeSync(data.trim(), util.Type.BASIC);
      return AuthCrypto.startsWith(payload, utf8Encode(AuthCrypto.MAGIC_V1)) ||
        AuthCrypto.startsWith(payload, utf8Encode(AuthCrypto.MAGIC_V2));
    } catch (e) {
      return false;
    }
  }

  private static async deriveKey(password: string, salt: Uint8Array, iterations: number): Promise<Uint8Array> {
    const kdf: cryptoFramework.Kdf = cryptoFramework.createKdf('PBKDF2|SHA256');
    const spec: cryptoFramework.PBKDF2Spec = {
      algName: 'PBKDF2',
      password: password,
      salt: salt,
      iterations: iterations,
      keySize: AuthCrypto.KEY_SIZE
    };
    const secret: cryptoFramework.DataBlob = await kdf.generateSecret(spec);
    return secret.data;
  }

  private static randomBytes(length: number): Uint8Array {
    return cryptoFramework.createRandom().generateRandomSync(length).data;
  }

  private static startsWith(data: Uint8Array, prefix: Uint8Array): boolean {
    if (data.length < prefix.length) {
      return false;
    }
    for (let i: number = 0; i < prefix.length; i++) {
      if (data[i] !== prefix[i]) {
        return false;
      }
    }
    return true;
  }

  private static concat(a: Uint8Array, b: Uint8Array): Uint8Array {
    if (a.length === 0) {
      return b;
    }
    if (b.length === 0) {
      return a;
    }
    const out: Uint8Array = new Uint8Array(a.length + b.length);
    out.set(a, 0);
    out.set(b, a.length);
    return out;
  }
}
