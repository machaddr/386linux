# Check swap

Run these commands after boot to see whether swap is active and how much
space is in use.

```sh
cat /proc/swaps
free -m
```

The image has a fully allocated 64 MiB `/swapfile` on ext4. The file
belongs to root and has mode `0600`. Expect 65,532 KiB of usable swap.
One 4 KiB page holds the header. SysVinit activates the file from
`/etc/fstab` before starting udev and turns it off during shutdown.

Keep swap enabled for regular use at 16 MiB. For a single boot with swap
disabled, enter `linux 386linux.noswap` at the SYSLINUX prompt. Use
`serial 386linux.noswap` to do the same over COM1.
