/*
 * YunX (云析) 鸿蒙版 - UTF-8 编解码
 * Copyright (C) 2026 CYQawa  (AGPL-3.0)
 *
 * 不依赖 Buffer/TextEncoder 的轻量实现，保证认证备份在不同 API 版本上编解码一致。
 */

/** 字符串转 UTF-8 字节（正确拼接代理对） */
export function utf8Encode(text: string): Uint8Array {
  const out: number[] = [];
  let i: number = 0;
  while (i < text.length) {
    let code: number = text.charCodeAt(i);
    if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
      const low: number = text.charCodeAt(i + 1);
      if (low >= 0xDC00 && low <= 0xDFFF) {
        code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
        i++;
      }
    }
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xC0 | (code >> 6));
      out.push(0x80 | (code & 0x3F));
    } else if (code < 0x10000) {
      out.push(0xE0 | (code >> 12));
      out.push(0x80 | ((code >> 6) & 0x3F));
      out.push(0x80 | (code & 0x3F));
    } else {
      out.push(0xF0 | (code >> 18));
      out.push(0x80 | ((code >> 12) & 0x3F));
      out.push(0x80 | ((code >> 6) & 0x3F));
      out.push(0x80 | (code & 0x3F));
    }
    i++;
  }
  const bytes: Uint8Array = new Uint8Array(out.length);
  for (let k: number = 0; k < out.length; k++) {
    bytes[k] = out[k];
  }
  return bytes;
}

/** UTF-8 字节转字符串 */
export function utf8Decode(bytes: Uint8Array): string {
  let out: string = '';
  let i: number = 0;
  while (i < bytes.length) {
    const b0: number = bytes[i];
    let code: number = -1;
    let need: number = 0;
    if (b0 < 0x80) {
      code = b0;
      need = 0;
    } else if (b0 >= 0xC0 && b0 < 0xE0) {
      code = b0 & 0x1F;
      need = 1;
    } else if (b0 >= 0xE0 && b0 < 0xF0) {
      code = b0 & 0x0F;
      need = 2;
    } else if (b0 >= 0xF0) {
      code = b0 & 0x07;
      need = 3;
    } else {
      i++;
      continue;
    }
    i++;
    if (i + need > bytes.length) {
      break;
    }
    for (let k: number = 0; k < need; k++) {
      code = (code << 6) | (bytes[i + k] & 0x3F);
    }
    i += need;
    if (code < 0 || code > 0x10FFFF) {
      code = 0xFFFD;
    }
    if (code >= 0x10000) {
      const v: number = code - 0x10000;
      out += String.fromCharCode(0xD800 + (v >> 10), 0xDC00 + (v & 0x3FF));
    } else {
      out += String.fromCharCode(code);
    }
  }
  return out;
}
