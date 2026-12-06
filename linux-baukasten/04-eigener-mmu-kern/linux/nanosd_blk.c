// SPDX-License-Identifier: GPL-2.0
/*
 * nanosd_blk.c - Linux-Blockgeraetetreiber fuer den eigenen SD-SPI-Controller
 * (sd_mac.v) des NanoSipeed-SoC. Macht die microSD-Karte unter /dev/nsd als
 * echtes Blockgeraet sichtbar -> der Kernel scannt die MBR-Partitionstabelle
 * (nsd1 ...) und VFAT kann die Karte mounten.
 *
 * Es ist der ERSTE echte MMIO-Treiber auf diesem selbstgebauten RV32IMA-Kern:
 * Konsole + Timer liefen bisher ueber SBI, hier greift Linux zum ersten Mal
 * per ioremap/readl/writel direkt auf ein SoC-Peripherieregister zu (die
 * Sv32-MMU uebersetzt die ioremap-Adresse, der Bus dekodiert 0x0200_4000).
 *
 * Hardware-Registerkarte (sd_mac.v, Basis aus dem Device-Tree):
 *   0x00 W CTRL   Bit0=init, Bit1=read, Bit2=write (startet die Aktion;
 *                 read/write setzen den Pufferzeiger auf 0)
 *   0x00 R STAT   Bit0=busy, Bit1=ready(Karte init), Bit2=error
 *   0x04 W BLK    Blocknummer (LBA, 512-Byte-Bloecke)
 *   0x08 W BUFPTR Pufferzeiger (0..511) setzen
 *   0x0C R BUFDATA Byte aus dem Lesepuffer (danach Zeiger++)
 *   0x0C W BUFDATA Byte in den Schreibpuffer (danach Zeiger++)
 *
 * Es gibt KEINE Interruptleitung vom Controller -> der Treiber pollt das
 * busy-Bit. Darum laeuft die Warteschlange blockierend (BLK_MQ_F_BLOCKING),
 * damit zwischen den Pollings geschlafen werden darf.
 */

#include <linux/module.h>
#include <linux/platform_device.h>
#include <linux/of.h>
#include <linux/blkdev.h>
#include <linux/blk-mq.h>
#include <linux/io.h>
#include <linux/delay.h>
#include <linux/slab.h>
#include <linux/mutex.h>
#include <linux/jiffies.h>

/* Registeroffsets */
#define R_CTRL    0x00
#define R_BLK     0x04
#define R_BUFPTR  0x08
#define R_BUFDATA 0x0C
#define R_DIV     0x14	/* SPI-Halbbit-Teiler: Reset langsam (Init), nach Init klein=schnell */

/* Schneller SPI-Teiler nach der Karten-Init: sysclk/(2*4) ~= 5 MHz @40,5 MHz. */
#define NSD_FAST_DIV 4

/* CTRL-Schreibbits */
#define CTRL_INIT  0x1
#define CTRL_READ  0x2
#define CTRL_WRITE 0x4

/* STAT-Lesebits */
#define STAT_BUSY  0x1
#define STAT_READY 0x2
#define STAT_ERR   0x4

#define NSD_SECTOR 512

struct nsd_dev {
	struct device		*dev;
	void __iomem		*base;
	struct gendisk		*disk;
	struct blk_mq_tag_set	tag_set;
	struct mutex		lock;	/* serialisiert den Zugriff auf den Controller */
};

static int nsd_major;

/* Wartet, bis der Controller nicht mehr busy ist (mit Timeout).
 * Zwischen den Pollings wird geschlafen (BLOCKING-Queue erlaubt das).
 */
static int nsd_wait_idle(struct nsd_dev *d, unsigned int ms)
{
	unsigned long tmo = jiffies + msecs_to_jiffies(ms);
	u32 st;

	udelay(2);	/* dem Controller einen Takt geben, busy zu setzen */
	for (;;) {
		st = readl(d->base + R_CTRL);
		if (st & STAT_ERR)
			return -EIO;
		if (!(st & STAT_BUSY))
			return 0;
		if (time_after(jiffies, tmo))
			return -ETIMEDOUT;
		/* Busy-Poll statt usleep_range: auf diesem Kern ist der hrtimer grob
		   (~250 ms/Schlaf laut Messung) -> usleep_range(20,60) kostete ~250 ms
		   PRO Sektor (Roh-HW-Schreiben dauert nur ~4,7 ms). cpu_relax() erkennt
		   das Idle-Ende sofort -> SD-Schreiben ~50x schneller (Deploy 30min->~35s). */
		cpu_relax();
	}
}

/* Einen 512-Byte-Block lesen (write=false) oder schreiben (write=true). */
static int nsd_rw_block(struct nsd_dev *d, sector_t lba, void *buf, bool write)
{
	u8 *p = buf;
	int i, ret;

	writel((u32)lba, d->base + R_BLK);
	if (write) {
		writel(0, d->base + R_BUFPTR);
		for (i = 0; i < NSD_SECTOR; i++)
			writel(p[i], d->base + R_BUFDATA);
		writel(CTRL_WRITE, d->base + R_CTRL);
	} else {
		writel(CTRL_READ, d->base + R_CTRL);
	}

	ret = nsd_wait_idle(d, 1500);
	if (ret)
		return ret;

	if (!write) {
		for (i = 0; i < NSD_SECTOR; i++)
			p[i] = readl(d->base + R_BUFDATA) & 0xff;
	}
	return 0;
}

/* Karte initialisieren (CMD0/ACMD41-Sequenz in Hardware; kann einige hundert
 * ms dauern, bis ACMD41 "bereit" meldet). */
static int nsd_init_card(struct nsd_dev *d)
{
	unsigned long tmo = jiffies + msecs_to_jiffies(4000);
	u32 st;

	writel(CTRL_INIT, d->base + R_CTRL);
	udelay(5);
	for (;;) {
		st = readl(d->base + R_CTRL);
		if (st & STAT_ERR)
			return -EIO;
		if ((st & STAT_READY) && !(st & STAT_BUSY)) {
			/* Init fertig -> SPI auf schnell umschalten (Datenphase). */
			writel(NSD_FAST_DIV, d->base + R_DIV);
			return 0;
		}
		if (time_after(jiffies, tmo))
			return -ETIMEDOUT;
		usleep_range(200, 500);
	}
}

/* Kapazitaet aus der MBR-Partitionstabelle ableiten (groesstes Partitionsende).
 * Der Controller liefert keine CSD -> so bekommen wir eine sinnvolle Groesse,
 * die mindestens alle Partitionen abdeckt. */
static sector_t nsd_probe_capacity(struct nsd_dev *d)
{
	sector_t cap = 0;
	u8 *mbr;
	int i;

	mbr = kmalloc(NSD_SECTOR, GFP_KERNEL);
	if (!mbr)
		return 0x100000;	/* 512 MB Notwert */

	if (nsd_rw_block(d, 0, mbr, false) == 0 &&
	    mbr[510] == 0x55 && mbr[511] == 0xAA) {
		for (i = 0; i < 4; i++) {
			u8 *e = mbr + 446 + 16 * i;
			u32 start = e[8] | (e[9] << 8) | (e[10] << 16) | (e[11] << 24);
			u32 num   = e[12] | (e[13] << 8) | (e[14] << 16) | (e[15] << 24);

			if (num && (sector_t)start + num > cap)
				cap = (sector_t)start + num;
		}
	}
	kfree(mbr);

	if (!cap)
		cap = 0x100000;		/* keine gueltige MBR -> 512 MB Standard */
	return cap;
}

/* blk-mq: eine Anfrage abarbeiten (Segment fuer Segment, Sektor fuer Sektor). */
static blk_status_t nsd_queue_rq(struct blk_mq_hw_ctx *hctx,
				 const struct blk_mq_queue_data *bd)
{
	struct request *req = bd->rq;
	struct nsd_dev *d = req->q->queuedata;
	bool write = (rq_data_dir(req) == WRITE);
	sector_t pos = blk_rq_pos(req);	/* in 512-Byte-Sektoren */
	struct req_iterator iter;
	struct bio_vec bv;
	blk_status_t status = BLK_STS_OK;

	blk_mq_start_request(req);
	mutex_lock(&d->lock);

	rq_for_each_segment(bv, req, iter) {
		void *kaddr = bvec_kmap_local(&bv);
		unsigned int off;

		for (off = 0; off < bv.bv_len; off += NSD_SECTOR) {
			if (nsd_rw_block(d, pos, kaddr + off, write)) {
				status = BLK_STS_IOERR;
				break;
			}
			pos++;
		}
		kunmap_local(kaddr);
		if (status != BLK_STS_OK)
			break;
	}

	mutex_unlock(&d->lock);
	blk_mq_end_request(req, status);
	return BLK_STS_OK;
}

static const struct blk_mq_ops nsd_mq_ops = {
	.queue_rq = nsd_queue_rq,
};

static const struct block_device_operations nsd_fops = {
	.owner = THIS_MODULE,
};

static int nsd_probe(struct platform_device *pdev)
{
	struct nsd_dev *d;
	int ret;

	d = devm_kzalloc(&pdev->dev, sizeof(*d), GFP_KERNEL);
	if (!d)
		return -ENOMEM;
	d->dev = &pdev->dev;
	mutex_init(&d->lock);

	d->base = devm_platform_ioremap_resource(pdev, 0);
	if (IS_ERR(d->base))
		return PTR_ERR(d->base);

	ret = nsd_init_card(d);
	if (ret) {
		dev_err(d->dev, "SD-Karte nicht initialisiert (%d)\n", ret);
		return ret;
	}

	d->tag_set.ops = &nsd_mq_ops;
	d->tag_set.nr_hw_queues = 1;
	d->tag_set.queue_depth = 1;
	d->tag_set.numa_node = NUMA_NO_NODE;
	d->tag_set.cmd_size = 0;
	d->tag_set.flags = BLK_MQ_F_BLOCKING;
	ret = blk_mq_alloc_tag_set(&d->tag_set);
	if (ret)
		return ret;

	d->disk = blk_mq_alloc_disk(&d->tag_set, d);
	if (IS_ERR(d->disk)) {
		ret = PTR_ERR(d->disk);
		goto out_tag;
	}

	d->disk->major = nsd_major;
	d->disk->first_minor = 0;
	d->disk->minors = 16;		/* erlaubt Partitionen nsd1.. */
	d->disk->fops = &nsd_fops;
	d->disk->private_data = d;
	snprintf(d->disk->disk_name, DISK_NAME_LEN, "nsd");

	blk_queue_logical_block_size(d->disk->queue, NSD_SECTOR);
	blk_queue_physical_block_size(d->disk->queue, NSD_SECTOR);
	set_capacity(d->disk, nsd_probe_capacity(d));

	platform_set_drvdata(pdev, d);

	ret = add_disk(d->disk);
	if (ret)
		goto out_disk;

	dev_info(d->dev, "NanoSipeed-SD bereit: /dev/nsd, %llu Sektoren (%llu MiB)\n",
		 (u64)get_capacity(d->disk),
		 ((u64)get_capacity(d->disk) * NSD_SECTOR) >> 20);
	return 0;

out_disk:
	put_disk(d->disk);
out_tag:
	blk_mq_free_tag_set(&d->tag_set);
	return ret;
}

static int nsd_remove(struct platform_device *pdev)
{
	struct nsd_dev *d = platform_get_drvdata(pdev);

	del_gendisk(d->disk);
	put_disk(d->disk);
	blk_mq_free_tag_set(&d->tag_set);
	return 0;
}

static const struct of_device_id nsd_of_match[] = {
	{ .compatible = "nanosipeed,sdspi" },
	{ }
};
MODULE_DEVICE_TABLE(of, nsd_of_match);

static struct platform_driver nsd_driver = {
	.probe	= nsd_probe,
	.remove	= nsd_remove,
	.driver	= {
		.name		= "nanosd",
		.of_match_table	= nsd_of_match,
	},
};

static int __init nsd_mod_init(void)
{
	int ret;

	nsd_major = register_blkdev(0, "nsd");
	if (nsd_major < 0)
		return nsd_major;

	ret = platform_driver_register(&nsd_driver);
	if (ret)
		unregister_blkdev(nsd_major, "nsd");
	return ret;
}

static void __exit nsd_mod_exit(void)
{
	platform_driver_unregister(&nsd_driver);
	unregister_blkdev(nsd_major, "nsd");
}

module_init(nsd_mod_init);
module_exit(nsd_mod_exit);

MODULE_DESCRIPTION("NanoSipeed SD-SPI Blockgeraetetreiber (eigener RV32IMA-SoC)");
MODULE_LICENSE("GPL");
