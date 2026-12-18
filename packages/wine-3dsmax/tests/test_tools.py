#!/usr/bin/env python3
import importlib.util
import os
import struct
import subprocess
import sys
import tempfile
from pathlib import Path


def load(name, path):
    spec = importlib.util.spec_from_file_location(name, path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def main():
    here = Path(__file__).parent
    # 在仓库里直接跑时脚本在父目录；Nix 测试把它们与测试文件拷进同一目录。
    base = here if (here / "mse2ms.py").is_file() else here.parent
    mse = load("mse2ms", base / "mse2ms.py")
    enc = load("ms_encoding", base / "ms-encoding.py")

    source = "测试ABC".encode()
    cipher = bytes.fromhex(
        "4303000000111111112222222288a4f1cfaac575077a90dd20091a33313e27f75c"
        "11988169ec43546b33f422295214"
    )
    assert mse.decrypt(cipher) == source, "已知向量解密失败"
    assert mse.decrypt(mse.encrypt_mse(source, key_field=1, tmp=2)) == source
    assert mse.decrypt(mse.encrypt_mse(b"", key_field=1, tmp=2)) == b""
    try:
        mse.decrypt(b"\x43" + b"\x00" * 11)
    except ValueError:
        pass
    else:
        raise AssertionError("截断的版本 1 头应报错")
    try:
        mse.encrypt_mse(source, mode=1)
    except ValueError:
        pass
    else:
        raise AssertionError("非 MODE 3 加密应明确拒绝")

    try:
        mse.encrypt_mse(b"ab\xffcd")
    except ValueError:
        pass
    else:
        raise AssertionError("源码含 0xFF 应拒绝（0xFF 是终止符）")

    try:
        mse.decrypt(mse.encrypt_mse(source, key_field=1, tmp=2)[:-1])
    except ValueError:
        pass
    else:
        raise AssertionError("缺少 0xFF 终止符应报错")

    # 固定随机源后，加密结果也应是确定的（不仅依赖自解密往返）。
    orig_urandom = mse.os.urandom
    mse.os.urandom = lambda n: bytes(n)
    try:
        encrypted = mse.encrypt_mse(source, key_field=0x11111111, tmp=0x22222222)
    finally:
        mse.os.urandom = orig_urandom
    assert encrypted.hex() == (
        "43030000001111111122222222"
        "000000000000000000000000000000000000000000000000"
        "ec43546b33f422295214"
    )

    # 版本 0 解密（LCG 加密 + 0xFF 终止符）。
    source0 = b'print "ok"'
    key = 0xECD6D157
    body = bytearray()
    for plain in source0:
        key = (key * 0x343FD + 0x269EC3) & 0xFFFFFFFF
        body.append((plain ^ ((key >> 16) & 0x7FFF)) & 0xFF)
    key = (key * 0x343FD + 0x269EC3) & 0xFFFFFFFF
    body.append((0xFF ^ ((key >> 16) & 0x7FFF)) & 0xFF)
    assert mse.decrypt(bytes(body)) == source0

    try:
        mse.decrypt(bytes(body[:-1]))
    except ValueError:
        pass
    else:
        raise AssertionError("版本 0 缺少 0xFF 终止符应报错")

    # 非 MODE 3 的解密分支（固定输入，期望值由参考实现生成）。
    mode_cases = [
        (
            0,
            "0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f",
        ),
        (
            1,
            "5ccd83b461cb741a5a2cde8979493fc1088beecb21272ab60fdb00a7d778b43677b859c00bf2a68c72cb513ea38f5391f7d14ddcb6",
        ),
        (
            2,
            "0b0c0d0e0f101112131415161718191a1b1c1d1e1f202122232425262728292a2b2c2d2e2f303132333435363738393a3b3c3d3e3f",
        ),
        (
            4,
            "5ccd83b461cb741a5a2cde8979493fc1088beecb21272ab60fdb00a7d778b43677b859c00bf2a68c72cb513ea38f5391f7d14ddcb6",
        ),
    ]
    for mode, expected in mode_cases:
        data = b"\x43" + struct.pack("<III", mode, 17, 7) + bytes(range(64))
        assert mse.decrypt(data).hex() == expected

    assert enc.detect(b"\xef\xbb\xbfabc")[0] == "UTF-8 (BOM)"
    assert enc.detect(b"")[0] == "空文件"
    assert enc.detect(b"abc")[0] == "ASCII (纯英文)"
    assert enc.detect("中文".encode())[0] == "UTF-8 (无 BOM)"
    assert enc.detect("中文".encode("gbk"))[0].startswith("GBK")
    assert enc.detect(b"\xff\xfe\x00\x00a\x00\x00\x00")[0] == "UTF-32"
    assert enc.detect(b"\x00\x00\xfe\xffa\x00\x00\x00")[0] == "UTF-32"

    with tempfile.TemporaryDirectory() as td:
        tdp = Path(td)
        (tdp / "a.mse").write_bytes(cipher)
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-d", td], check=False
        ).returncode
        assert rc == 0 and (tdp / "a.ms").read_bytes() == source
        out = tdp / "b.ms"
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), str(tdp / "a.mse"), str(out)],
            check=False,
        ).returncode
        assert rc == 0 and out.read_bytes() == source
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), str(tdp / "missing.mse")],
            check=False,
            capture_output=True,
        ).returncode
        assert rc != 0

        # 默认拒绝覆盖已有 .ms；--force 才覆盖。
        existing = tdp / "a.ms"
        existing.write_bytes(b"KEEP-ME")
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-d", td],
            check=False,
            capture_output=True,
        ).returncode
        assert rc != 0 and existing.read_bytes() == b"KEEP-ME"
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-d", td, "--force"],
            check=False,
            capture_output=True,
        ).returncode
        assert rc == 0 and existing.read_bytes() == source

        # 重加密 CLI。
        src_ms = tdp / "reencrypt.ms"
        src_ms.write_bytes(source)
        out_mse = tdp / "reencrypt-out.mse"
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-e", str(src_ms), str(out_mse)],
            check=False,
            capture_output=True,
        ).returncode
        assert rc == 0 and mse.decrypt(out_mse.read_bytes()) == source

        # 符号链接与悬空链接都拒绝写入，避免写穿链接或绕过覆盖保护。
        target = tdp / "target.bin"
        target.write_bytes(b"KEEP-TARGET")
        link = tdp / "link.mse"
        link.symlink_to(target)
        rc = subprocess.run(
            [
                sys.executable,
                str(base / "mse2ms.py"),
                "-e",
                str(src_ms),
                str(link),
                "--force",
            ],
            check=False,
            capture_output=True,
        ).returncode
        assert rc != 0 and target.read_bytes() == b"KEEP-TARGET" and link.is_symlink()

        dangling = tdp / "dangling.mse"
        dangling.symlink_to(tdp / "no-such")
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-e", str(src_ms), str(dangling)],
            check=False,
            capture_output=True,
        ).returncode
        assert rc != 0 and not (tdp / "no-such").exists()

        # -e 默认输出名与源相同（same.mse）时必须拒绝，不能把源覆盖成二次加密。
        same = tdp / "same.mse"
        same.write_bytes(cipher)
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-e", str(same), "--force"],
            check=False,
            capture_output=True,
        ).returncode
        assert rc != 0 and same.read_bytes() == cipher

        # mkstemp 固定 0600：覆盖时保留普通权限位，新建按 umask。
        forced = tdp / "forced.mse"
        forced.write_bytes(b"old")
        os.chmod(forced, 0o640)
        rc = subprocess.run(
            [
                sys.executable,
                str(base / "mse2ms.py"),
                "-e",
                str(src_ms),
                str(forced),
                "--force",
            ],
            check=False,
            capture_output=True,
        ).returncode
        assert rc == 0 and (forced.stat().st_mode & 0o777) == 0o640
        # setuid 不继承；沙箱里 chmod setuid 会 EPERM，能设才断言。
        special = tdp / "special.mse"
        special.write_bytes(b"old")
        try:
            os.chmod(special, 0o4755)
        except PermissionError:
            pass
        else:
            rc = subprocess.run(
                [
                    sys.executable,
                    str(base / "mse2ms.py"),
                    "-e",
                    str(src_ms),
                    str(special),
                    "--force",
                ],
                check=False,
                capture_output=True,
            ).returncode
            assert rc == 0 and (special.stat().st_mode & 0o7777) == 0o755
        fresh = tdp / "fresh.mse"
        rc = subprocess.run(
            [sys.executable, str(base / "mse2ms.py"), "-e", str(src_ms), str(fresh)],
            check=False,
            capture_output=True,
        ).returncode
        umask = os.umask(0)
        os.umask(umask)
        assert rc == 0 and (fresh.stat().st_mode & 0o777) == (0o666 & ~umask)

        # ms-encoding 退出码。
        rc = subprocess.run(
            [sys.executable, str(base / "ms-encoding.py")],
            check=False,
            capture_output=True,
        ).returncode
        assert rc == 2
        rc = subprocess.run(
            [sys.executable, str(base / "ms-encoding.py"), str(tdp / "missing")],
            check=False,
            capture_output=True,
        ).returncode
        assert rc == 1


if __name__ == "__main__":
    main()
