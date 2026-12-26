// SPDX-License-Identifier: GPL-2.0
/*
 * hello_nanosipeed.c – Ein vollstaendiges, lauffaehiges Linux-Kernel-Modul fuer
 * den selbst gebauten RISC-V (und jedes andere Linux). Es legt ein misc-Zeichen-
 * geraet /dev/nanosipeed an:
 *   - Lesen liefert eine Begruessung samt Zaehler, wie oft gelesen wurde.
 *   - Schreiben nimmt Text entgegen und protokolliert ihn im Kernel-Log.
 * Zusaetzlich ein Modulparameter "name" und ein sysfs-Attribut mit dem Zaehler.
 *
 * Bauen:   make            (gegen das Kernel-Verzeichnis in KDIR, siehe Makefile)
 * Laden:   sudo insmod hello_nanosipeed.ko name=Mammut
 * Nutzen:  cat /dev/nanosipeed ; echo "hi" > /dev/nanosipeed ; dmesg | tail
 * Entladen: sudo rmmod hello_nanosipeed
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/init.h>
#include <linux/fs.h>
#include <linux/miscdevice.h>
#include <linux/uaccess.h>
#include <linux/atomic.h>
#include <linux/version.h>

#define DEVICE_NAME "nanosipeed"
#define MSG_MAX     256

static char *name = "Welt";
module_param(name, charp, 0444);
MODULE_PARM_DESC(name, "Name in der Begruessung (Standard: Welt)");

static atomic_t read_count = ATOMIC_INIT(0);

/* ---- read(): Begruessung + Zaehler zurueckgeben ---- */
static ssize_t ns_read(struct file *f, char __user *buf, size_t len, loff_t *off)
{
	char msg[MSG_MAX];
	int n, c;

	/* Nur einmal pro open() etwas liefern (EOF bei *off>0). */
	if (*off > 0)
		return 0;

	c = atomic_inc_return(&read_count);
	n = snprintf(msg, sizeof(msg),
		     "Hallo %s, vom eigenen RISC-V-Kernel-Modul!\n"
		     "Dies ist Lesezugriff Nr. %d.\n", name, c);
	if (n > (int)len)
		n = (int)len;
	if (copy_to_user(buf, msg, n))
		return -EFAULT;

	*off += n;
	return n;
}

/* ---- write(): Text entgegennehmen und ins Kernel-Log schreiben ---- */
static ssize_t ns_write(struct file *f, const char __user *buf, size_t len, loff_t *off)
{
	char msg[MSG_MAX];
	size_t n = min(len, (size_t)(MSG_MAX - 1));

	if (copy_from_user(msg, buf, n))
		return -EFAULT;
	msg[n] = '\0';
	pr_info("%s: empfangen: %s", DEVICE_NAME, msg);
	return len; /* so tun, als haetten wir alles verarbeitet */
}

static const struct file_operations ns_fops = {
	.owner = THIS_MODULE,
	.read  = ns_read,
	.write = ns_write,
	.llseek = default_llseek,
};

static struct miscdevice ns_misc = {
	.minor = MISC_DYNAMIC_MINOR,
	.name  = DEVICE_NAME,
	.fops  = &ns_fops,
	.mode  = 0666,
};

/* ---- sysfs: /sys/class/misc/nanosipeed/reads zeigt den Zaehler ---- */
static ssize_t reads_show(struct device *d, struct device_attribute *a, char *buf)
{
	return sysfs_emit(buf, "%d\n", atomic_read(&read_count));
}
static DEVICE_ATTR_RO(reads);

static int __init ns_init(void)
{
	int ret = misc_register(&ns_misc);
	if (ret) {
		pr_err("%s: misc_register fehlgeschlagen: %d\n", DEVICE_NAME, ret);
		return ret;
	}
	ret = device_create_file(ns_misc.this_device, &dev_attr_reads);
	if (ret)
		pr_warn("%s: sysfs-Attribut konnte nicht angelegt werden\n", DEVICE_NAME);

	pr_info("%s: geladen. /dev/%s ist bereit (name=\"%s\").\n",
		DEVICE_NAME, DEVICE_NAME, name);
	return 0;
}

static void __exit ns_exit(void)
{
	device_remove_file(ns_misc.this_device, &dev_attr_reads);
	misc_deregister(&ns_misc);
	pr_info("%s: entladen. Insgesamt %d Lesezugriffe.\n",
		DEVICE_NAME, atomic_read(&read_count));
}

module_init(ns_init);
module_exit(ns_exit);

MODULE_LICENSE("GPL");
MODULE_AUTHOR("Mammut");
MODULE_DESCRIPTION("Beispiel-Zeichengeraet fuer den NanoSipeed-RISC-V (Buch-Begleitmodul)");
MODULE_VERSION("1.0");
