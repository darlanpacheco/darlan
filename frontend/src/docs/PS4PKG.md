## Tool
`src/tools/ps4_pkg.py`, one Python file, extracts a PS4 `.pkg` (fake PKG, "fPKG") into the game folder: `sce_sys/` with the
package entries (param.sfo, icons, trophies, license) and the game files of the PFS image (`eboot.bin`, `sce_module`,
`.pak` files...). It is not a core and the frontend does not call it.

```
python3 src/tools/ps4_pkg.py -i <file.pkg> [-o <output folder>] [-s|--info]
```
`-o` is the folder to create (parents included). Without it the folder is `<folder of the pkg>/<title id>`. `-s` (`--info`) prints the content id, title id, title,
version, category and flags and extracts nothing. Needs `python3` and the `cryptography` package.

## Source
Ported to Python from the PKG extractor of shadPS4 (GPL-2.0-or-later), its keys and its entry names table.
```
repository    https://github.com/AzaharPlus/shadPS4Plus (fork of https://github.com/shadps4-emu/shadPS4)
files         src/core/file_format/pkg.cpp, pkg_type.cpp, pfs.h, src/core/crypto/crypto.cpp, keys.h
commit        bd9aa7ec109280c1ad9f392e5b79010f2771cf3b
date          2026-11-18
```
The license is in `src/licenses/shadps4.md`. The format knowledge also follows flatz's `pkg_pfs_tool` and `unpkg`.

## What it does
- Reads the PKG header and entry table, decrypts the entries with key index 3 (SHA-256 of the entry's 32 bytes and
  derived key 3, then AES-128-CBC).
- Derived key 3 comes from entry `entry_keys` (RSA-2048, PKCS#1 v1.5); the image key (`image_key`) gives `ekpfs` with
  the fake-PKG RSA key. Both keys are public and in shadPS4.
- PFS image: data and tweak keys from HMAC-SHA256(`ekpfs`, 1 and the seed at `pfs_image_offset + 0x370`), AES-128-XTS
  in sectors of 0x1000 with the absolute sector number as tweak, PFSC blocks of 0x10000 (raw or zlib).
- Walks the inner PFS from its superblock (inodes of 0xA8 bytes from block 1, directories as dirent lists) and writes
  the `uroot` folder.

## Differences from shadPS4
- The inner PFS is walked by inode and directory, not by shadPS4's block scan for `flat_path_table`.
- The padded bytes of an encrypted entry are read from the file; shadPS4 reads past its buffer.
- Every entry with key index 3 is decrypted, not only ids 0x400 to 0x403.
- Names with `/`, `.` or `..` are refused.
- A PKG that is not a fake PKG (retail, console-bound) fails with a clear message: no console keys are included.

## State
Tested only with a synthetic PKG built from the same keys (entries, XTS, PFSC raw and zlib, nested folders); no real PS4
package was available. Run it on a real fPKG before trusting the inode layout of big games.
