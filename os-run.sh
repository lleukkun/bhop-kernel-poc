#!/bin/sh
# Boots the OS kernel (build/os.bin, or OSBIN=FILE) with the file tree in build/root
# (user/build.sh) as modules, each with its path in the tree after its name,
# and the console on stdio. KEYMAP=fi picks the PS/2 keyboard's keymap (us
# by default); INIT=/bin/zsh starts zsh instead of /bin/sh (bsh); DISK=FILE
# is the first IDE disk (hda), DISK2, DISK3 and DISK4 the others (hdb,
# hdc, hdd); a FILE can be any QEMU drive, blkdebug:CONFIG:IMAGE say.
# SATA=FILE (and SATA2) is a disk on an AHCI controller (sda, sdb).
# USBBS=4096 gives the USB stick 4 KiB sectors (QEMU's IDE and AHCI
# disks have only 512-byte ones).
# USB=1 adds an xHCI controller with a USB keyboard (which then takes the
# keys QEMU is given); USBDISK=FILE a USB stick (sda) on it, USB or not.
# MEM=8G gives it more memory than 512 MiB. INIT=/bin/desktop boots into
# Weston (and Firefox, with its disk as DISK), KARGS=splash behind the
# splash screen (./os-desktop.sh does both); INIT=/bin/zsh into zsh.
# The network card is an e1000e on QEMU's user network (10.0.2.15, by
# DHCP; the host is 10.0.2.2); NIC=e1000 picks the older card (no MSI:
# its PCI pin, through the IO-APIC), NIC=none none at all;
# HOSTFWD=tcp:127.0.0.1:8080-:80 forwards a port of the host's to the guest.
# ACCEL=tcg runs it without KVM.
# AUDIO=pa (or pipewire, or wav,path=FILE) gives it a sound card, an
# Intel HD audio one with a line out, played through QEMU's backend of
# that name.
# Extra arguments go to QEMU: -display gtk shows the screen, to type on.
cd "$(dirname "$0")"
# A symbolic link in the tree (to a file in its directory) is one more
# path of its target's module.
mods=$(cd build/root && { find . -type l -printf 'L %h/%l %p\n'; find . -type f -printf 'F %p\n' | sort; } |
    awk '$1 == "L" { links[$2] = links[$2] " " substr($3, 2); next }
         { p = substr($2, 2); m = m (m == "" ? "" : ",") "build/root" p " " p links[$2] }
         END { print m }')
set -- -append "keymap=${KEYMAP:-us}${INIT:+ init=$INIT}${KARGS:+ $KARGS}" \
    ${DISK:+-drive "file=$DISK,format=raw,if=ide,index=0"} ${DISK2:+-drive "file=$DISK2,format=raw,if=ide,index=1"} \
    ${DISK3:+-drive "file=$DISK3,format=raw,if=ide,index=2"} ${DISK4:+-drive "file=$DISK4,format=raw,if=ide,index=3"} "$@"
if [ -n "${SATA:-}" ]; then
    set -- -device ahci,id=ahci -drive "if=none,id=sata0,format=raw,file=$SATA" \
        -device ide-hd,drive=sata0,bus=ahci.0 \
        ${SATA2:+-drive "if=none,id=sata1,format=raw,file=$SATA2" -device ide-hd,drive=sata1,bus=ahci.1} "$@"
fi
# Prepended, so last first: the stick, then the controller in front of it.
if [ -n "${USBDISK:-}" ] && [ -n "${USBBS:-}" ]; then      # usb-storage keeps 512: a SCSI disk of its own on usb-bot
    set -- -drive "if=none,id=stick,format=raw,file=$USBDISK" -device usb-bot,id=bot,bus=xhci.0 \
        -device "scsi-hd,bus=bot.0,drive=stick,logical_block_size=$USBBS,physical_block_size=$USBBS" "$@"
elif [ -n "${USBDISK:-}" ]; then
    set -- -drive "if=none,id=stick,format=raw,file=$USBDISK" -device usb-storage,bus=xhci.0,drive=stick "$@"
fi
if [ -n "${USB:-}" ] || [ -n "${USBDISK:-}" ]; then
    set -- -device qemu-xhci,id=xhci ${USB:+-device usb-kbd,bus=xhci.0} "$@"
fi
if [ -n "${AUDIO:-}" ]; then                # an HD audio card, its sound to QEMU's backend AUDIO
    set -- -audiodev "$AUDIO,id=snd0" -device intel-hda -device hda-output,audiodev=snd0 "$@"
fi
if [ "${NIC:-e1000e}" = none ]; then
    set -- -nic none "$@"
else
    set -- -nic "user,model=${NIC:-e1000e}${HOSTFWD:+,hostfwd=$HOSTFWD}" "$@"
fi
exec qemu-system-x86_64 -accel "${ACCEL:-kvm}" -accel tcg -cpu max -m "${MEM:-512}" -kernel "${OSBIN:-build/os.bin}" -initrd "$mods" \
    -serial stdio -display none -no-reboot -device isa-debug-exit,iobase=0xf4,iosize=0x04 "$@"
