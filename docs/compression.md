# Archives on a small machine

On a 16 MiB system, start with gzip. Archiving and compression are separate
steps in this example, so you can check the tar file before compressing it.

```sh
tar -cf backup.tar directory/
gzip -1 backup.tar
tar -tzf backup.tar.gz
```

If you need to exchange files with another system, use ZIP. To see the files
in an archive before unpacking it, use `bsdtar -tf archive.zip`.

```sh
bsdtar --format=zip -cf backup.zip directory/
bsdtar -xf backup.zip
```

## Low-memory presets

- **7z** uses `7zz a -mx=1 -md=512k -mmt=1 backup.7z directory/`.
  Extract with `7zz x backup.7z`.
- **bzip2** uses `bzip2 -1`. Extract with `bunzip2`.
- **XZ and LZMA** use `xz -T1 -0` and `xz --format=lzma -0` respectively.
- **lzip** uses `lzip -0`.
- **Zstandard** uses `zstd --single-thread -1`.
- **Brotli** uses `brotli -q 1`.
- **LZ4 and LZO** use `lz4` and `lzop`.
- **Unix compress (.Z)** uses `compress`. Extract to stdout with
  `compress -dc file.Z`.

GNU tar and cpio, as well as bsdtar and bsdcpio, are installed. 7zz and
libarchive can also read RAR, ISO and CAB. RAR support is extraction-only
and some encryption methods may be unsupported. Run `7zz i` for the
available codecs. An archive made with a large dictionary can take more
memory to unpack, even if you normally compress at a low setting.
