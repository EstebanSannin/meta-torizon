FILESEXTRAPATHS:prepend := "${THISDIR}/${BPN}:"

ALTERNATIVE_PRIORITY[resolv-conf] = "300"

SRC_URI:append = " \
    file://0001-tmpfiles-tmp.conf-reduce-cleanup-age-to-half.patch \
    file://0002-systemd-networkd-wait-online.service.in-use-any-by-d.patch \
    file://0003-emergency-rescue.service.in-Use-torizon-specific-scr.patch \
    file://80-torizon-networkd.preset \
    file://systemd-timesyncd-update.service \
    file://torizon-recover \
"

PACKAGECONFIG:append = " resolved networkd"
RRECOMMENDS:${PN}:remove = "os-release"

# systemd-conf is needed to make Torizon Cloud docker-compose updates work.
# Change it to a depency instead of reccomends, if NO_RECCOMENDS is used the
# OTA will still work.
RRECOMMENDS:${PN}:remove = "systemd-conf"
RDEPENDS:${PN}:append = " systemd-conf"

# /var is expected to be rw, so drop volatile-binds service files
RDEPENDS:${PN}:remove = "volatile-binds"
RDEPENDS:${PN} += "bash"

DEF_FALLBACK_NTP_SERVERS = "time.cloudflare.com time1.google.com time2.google.com time3.google.com time4.google.com"

# Since 'sota.conf.inc' is export '0' into SOURCE_DATE_EPOCH, we populate this variable locally with the default
# value calculated by Yocto, as this value is used to do an initial system clock setup.
SOURCE_DATE_EPOCH = "${@get_source_date_epoch_value(d)}"

EXTRA_OEMESON += ' \
	-Dntp-servers="${DEF_FALLBACK_NTP_SERVERS}" \
'

PACKAGE_WRITE_DEPS:append = " ${@bb.utils.contains('DISTRO_FEATURES','systemd','systemd-systemctl-native','',d)}"
pkg_postinst:${PN}:append () {
	if ${@bb.utils.contains('DISTRO_FEATURES','systemd','true','false',d)}; then
		if [ -n "$D" ]; then
			OPTS="--root=$D"
		fi
		# Disable reboot when Ctrl+Alt+Del is pressed on a USB keyboard
		systemctl $OPTS mask ctrl-alt-del.target
	fi
}

# This allows for udevd automounting with mounts accessible to all.
do_configure:prepend() {
    sed -i '/PrivateMounts=yes/d' ${S}/units/systemd-udevd.service.in
}

do_install:append() {
    if ${@bb.utils.contains('FILESYSTEM_PERMS_TABLES', 'files/fs-perms-volatile-log.txt', 'true', 'false', d)}; then
        sed -i '/^d \/var\/log /d' ${D}${nonarch_libdir}/tmpfiles.d/var.conf
        echo 'L+ /var/log - - - - /var/volatile/log' >> ${D}${nonarch_libdir}/tmpfiles.d/00-create-volatile.conf
    else
        # Make sure /var/log is not a link to volatile (e.g. after system updates)
        sed -i '/\[Service\]/aExecStartPre=-/bin/rm -f /var/log' ${D}${systemd_system_unitdir}/systemd-journal-flush.service
    fi

    # Workaround for https://github.com/systemd/systemd/issues/11329
    install -m 0644 ${UNPACKDIR}/systemd-timesyncd-update.service ${D}${systemd_system_unitdir}
    ln -sf ../systemd-timesyncd-update.service ${D}${systemd_system_unitdir}/sysinit.target.wants/systemd-timesyncd-update.service

    # The default SaveIntervalSec (60 secs) is too frequent, change to 1 hour
    sed -i -e "s/^.*SaveIntervalSec.*$/SaveIntervalSec=3600/" ${D}${sysconfdir}/systemd/timesyncd.conf

    install -m 755 ${UNPACKDIR}/torizon-recover ${D}${nonarch_libdir}/systemd

    # Keep systemd-networkd-wait-online.service disabled: networkd manages no
    # link and NetworkManager-wait-online.service provides network-online.target.
    # A postinst "disable" is not enough, enabling systemd-networkd.service and
    # the preset-all in do_rootfs enable it again through Also= and
    # 90-systemd.preset.
    if ${@bb.utils.contains('PACKAGECONFIG', 'networkd', 'true', 'false', d)}; then
        sed -i '/^Also=systemd-networkd-wait-online.service$/d' ${D}${systemd_system_unitdir}/systemd-networkd.service
        if grep -q '^Also=.*systemd-networkd-wait-online' ${D}${systemd_system_unitdir}/systemd-networkd.service; then
            bbfatal "systemd-networkd.service still lists systemd-networkd-wait-online.service in Also="
        fi
        install -m 0644 ${UNPACKDIR}/80-torizon-networkd.preset ${D}${systemd_unitdir}/system-preset/
    fi
}

FILES:${PN}-networkd += "${systemd_unitdir}/system-preset/80-torizon-networkd.preset"
