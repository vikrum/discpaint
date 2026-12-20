// Read-only MMC introspection of the attached optical drive, via HoloDisc's own
// CSCSIBurner layer. Sends only INQUIRY / TEST UNIT READY / GET CONFIGURATION /
// MODE SENSE / READ DISC|TRACK INFORMATION / GET PERFORMANCE / READ DISC STRUCTURE /
// READ FORMAT CAPACITIES. Nothing that writes, calibrates or formats.
#include "holodisc_scsi.h"
#include <stdio.h>
#include <string.h>
#include <stdlib.h>

static hd_drive *D;
static uint8_t buf[65536];

static unsigned be16(const uint8_t *p) { return (p[0] << 8) | p[1]; }
static unsigned be32(const uint8_t *p) { return ((unsigned)p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3]; }

static int run(const char *name, const uint8_t *cdb, int len, uint32_t alloc) {
    memset(buf, 0, sizeof buf);
    hd_exec_result r = hd_exec_cdb(D, cdb, (uint8_t)len, alloc ? buf : NULL, alloc, alloc ? HD_DIR_READ : HD_DIR_NONE, 30000);
    if (r.io_return != 0 || r.scsi_status != 0) {
        printf("%-28s FAILED io=0x%08X status=%u sense=%X/%02X/%02X\n", name, (unsigned)r.io_return, r.scsi_status,
               r.sense_key, r.asc, r.ascq);
        return -1;
    }
    printf("%-28s ok (%llu bytes)\n", name, (unsigned long long)r.transferred);
    return (int)r.transferred;
}

static void hexdump(const uint8_t *p, int n) {
    for (int i = 0; i < n; i++) printf("%02X%s", p[i], (i % 16 == 15 || i == n - 1) ? "\n" : " ");
}

static const char *profile_name(unsigned p) {
    switch (p) {
    case 0x08: return "CD-ROM"; case 0x09: return "CD-R"; case 0x0A: return "CD-RW";
    case 0x10: return "DVD-ROM"; case 0x11: return "DVD-R Seq"; case 0x12: return "DVD-RAM";
    case 0x13: return "DVD-RW RO"; case 0x14: return "DVD-RW Seq"; case 0x15: return "DVD-R DL Seq";
    case 0x16: return "DVD-R DL Jump"; case 0x1A: return "DVD+RW"; case 0x1B: return "DVD+R";
    case 0x2B: return "DVD+R DL"; case 0x40: return "BD-ROM"; case 0x41: return "BD-R SRM"; default: return "?";
    }
}

static const char *feature_name(unsigned f) {
    switch (f) {
    case 0x0000: return "Profile List"; case 0x0001: return "Core"; case 0x0002: return "Morphing";
    case 0x0003: return "Removable Medium"; case 0x0010: return "Random Readable"; case 0x001D: return "Multi-Read";
    case 0x001E: return "CD Read"; case 0x001F: return "DVD Read"; case 0x0020: return "Random Writable";
    case 0x0021: return "Incremental Streaming Writable"; case 0x0023: return "Formattable";
    case 0x0024: return "Hardware Defect Mgmt"; case 0x0025: return "Write Once"; case 0x0026: return "Restricted Overwrite";
    case 0x0027: return "CD-RW CAV Write"; case 0x0028: return "MRW"; case 0x002A: return "DVD+RW";
    case 0x002B: return "DVD+R"; case 0x002C: return "Rigid Restricted Overwrite"; case 0x002D: return "CD TAO";
    case 0x002E: return "CD Mastering (SAO/Raw)"; case 0x002F: return "DVD-R/-RW Write"; case 0x0033: return "Layer Jump Recording";
    case 0x0037: return "CD-RW Media Write"; case 0x003A: return "DVD+RW DL"; case 0x003B: return "DVD+R DL";
    case 0x0100: return "Power Management"; case 0x0101: return "SMART"; case 0x0102: return "Embedded Changer";
    case 0x0103: return "CD Audio External Play"; case 0x0104: return "Microcode Upgrade"; case 0x0105: return "Timeout";
    case 0x0106: return "DVD CSS"; case 0x0107: return "Real Time Streaming"; case 0x0108: return "Drive Serial Number";
    case 0x0109: return "Media Serial Number"; case 0x010A: return "Disc Control Blocks"; case 0x010B: return "DVD CPRM";
    case 0x010C: return "Firmware Information"; case 0x010D: return "AACS"; default: return "";
    }
}

int main(void) {
    hd_drive_info info[8];
    int n = hd_enumerate_drives(info, 8);
    if (n < 1) { printf("no optical drive found\n"); return 1; }
    printf("drive: %s %s rev %s via %s (%s)\n\n", info[0].vendor, info[0].product, info[0].revision,
           info[0].interconnect, info[0].bsd_name);
    int32_t err = 0;
    D = hd_open_drive(info[0].entry_id, &err);
    if (!D) { printf("open failed: IOReturn 0x%08X (quit HoloDisc / other burning apps and retry)\n", (unsigned)err); return 1; }

    uint8_t tur[6] = {0x00};
    run("TEST UNIT READY", tur, 6, 0);

    // GET CONFIGURATION, RT=0: every feature the drive knows, current or not.
    uint8_t gc[10] = {0x46, 0x00, 0, 0, 0, 0, 0, 0xFF, 0xF0, 0};
    int got = run("GET CONFIGURATION (all)", gc, 10, 0xFFF0);
    if (got > 8) {
        unsigned total = be32(buf) + 4;
        if (total > (unsigned)got) total = (unsigned)got;
        printf("  current profile: 0x%04X %s\n", be16(buf + 6), profile_name(be16(buf + 6)));
        for (unsigned off = 8; off + 4 <= total;) {
            unsigned code = be16(buf + off), ver = (buf[off + 2] >> 2) & 0xF, cur = buf[off + 2] & 1, alen = buf[off + 3];
            const uint8_t *d = buf + off + 4;
            if (code == 0x0000) {
                printf("  profiles:");
                for (unsigned i = 0; i + 4 <= alen; i += 4)
                    printf(" %04X%s(%s)", be16(d + i), (d[i + 2] & 1) ? "*" : "", profile_name(be16(d + i)));
                printf("\n");
            } else {
                printf("  feature %04X v%u %s %-30s", code, ver, cur ? "CURRENT" : "       ", feature_name(code));
                if (code == 0x0021 && alen >= 4) printf(" dataBlockTypes=%04X BUF=%u", be16(d), d[2] & 1);
                if (code == 0x002F && alen >= 4) printf(" BUF=%u RDL=%u TestWrite=%u DVD-RW=%u", (d[0] >> 6) & 1, (d[0] >> 3) & 1, (d[0] >> 2) & 1, (d[0] >> 1) & 1);
                if (code == 0x0107 && alen >= 1) printf(" RBCB=%u SCS=%u MP2A=%u WSPD=%u SW=%u", (d[0] >> 4) & 1, (d[0] >> 3) & 1, (d[0] >> 2) & 1, (d[0] >> 1) & 1, d[0] & 1);
                if (code == 0x0105 && alen >= 4) printf(" G=%u unitLength=%u", d[0] & 1, be16(d + 2));
                if (code == 0x0001 && alen >= 4) printf(" physIf=0x%08X", be32(d));
                printf("\n");
            }
            off += 4 + alen;
        }
    }

    // MODE SENSE(10): 0x2A capabilities, 0x05 write parameters (current values).
    uint8_t ms2a[10] = {0x5A, 0x08, 0x2A, 0, 0, 0, 0, 0x01, 0x00, 0};
    got = run("MODE SENSE page 2A", ms2a, 10, 256);
    if (got > 8) {
        const uint8_t *p = buf + 8 + be16(buf + 6);
        printf("  writes: CD-R=%u CD-RW=%u DVD-R=%u DVD-RAM=%u  TestWrite=%u BUF=%u\n", p[3] & 1, (p[3] >> 1) & 1,
               (p[3] >> 4) & 1, (p[3] >> 5) & 1, (p[3] >> 2) & 1, (p[4] >> 7) & 1);
        if (p[1] >= 0x1C) {
            printf("  buffer=%u KB  curWrite=%u kB/s  write speed descriptors:", be16(p + 12), be16(p + 28));
            unsigned nd = be16(p + 30);
            for (unsigned i = 0; i < nd && 32 + i * 4 + 4 <= (unsigned)p[1] + 2; i++) printf(" %u", be16(p + 32 + i * 4 + 2));
            printf(" kB/s\n");
        }
    }
    uint8_t ms05[10] = {0x5A, 0x08, 0x05, 0, 0, 0, 0, 0x00, 0x80, 0};
    got = run("MODE SENSE page 05", ms05, 10, 128);
    if (got > 8) {
        const uint8_t *p = buf + 8 + be16(buf + 6);
        static const char *wt[] = {"Packet/Incremental", "TAO", "SAO/DAO", "Raw", "Layer Jump"};
        unsigned t = p[2] & 0xF;
        printf("  write type=%u (%s) BUFE=%u testWrite=%u LS_V=%u multisession=%u trackMode=%u dataBlockType=%u FP=%u packetSize=%u\n",
               t, t < 5 ? wt[t] : "?", (p[2] >> 6) & 1, (p[2] >> 4) & 1, (p[2] >> 5) & 1, p[3] >> 6, p[3] & 0xF,
               p[4] & 0xF, (p[3] >> 5) & 1, be32(p + 10));
        printf("  raw: "); hexdump(p, p[1] + 2 > 60 ? 60 : p[1] + 2);
    }

    uint8_t rdi[10] = {0x51, 0, 0, 0, 0, 0, 0, 0x01, 0x00, 0};
    got = run("READ DISC INFORMATION", rdi, 10, 256);
    if (got > 8) {
        static const char *ds[] = {"blank", "incomplete/appendable", "complete", "other"};
        printf("  disc status=%s lastSession=%u erasable=%u firstTrack=%u sessions=%u lastTrackInLastSession=%u OPC tables=%u\n",
               ds[buf[2] & 3], (buf[2] >> 2) & 3, (buf[2] >> 4) & 1, buf[3], buf[4], buf[6], got > 33 ? buf[33] : 0);
    }
    uint8_t rti[10] = {0x52, 0x01, 0, 0, 0, 1, 0, 0, 48, 0};
    got = run("READ TRACK INFORMATION t1", rti, 10, 48);
    if (got > 8) {
        printf("  track mode=%u blank=%u RT=%u packet=%u FP=%u NWA_V=%u start=%u NWA=%u free=%u size=%u\n", buf[5] & 0xF,
               (buf[6] >> 6) & 1, (buf[6] >> 7) & 1, (buf[6] >> 5) & 1, (buf[6] >> 4) & 1, buf[7] & 1, be32(buf + 8),
               be32(buf + 12), be32(buf + 16), be32(buf + 24));
    }
    uint8_t gp[12] = {0xAC, 0, 0, 0, 0, 0, 0, 0, 0, 16, 0x03, 0};
    got = run("GET PERFORMANCE (write spd)", gp, 12, 8 + 16 * 16);
    if (got > 8) {
        for (int off = 8; off + 16 <= got; off += 16)
            printf("  WRC=%u RDD=%u Exact=%u MRW=%u  endLBA=%u  read=%u kB/s  write=%u kB/s\n", (buf[off] >> 3) & 3, (buf[off] >> 2) & 1,
                   (buf[off] >> 1) & 1, buf[off] & 1, be32(buf + off + 4), be32(buf + off + 8), be32(buf + off + 12));
    }
    uint8_t gp0[12] = {0xAC, 0x04, 0, 0, 0, 0, 0, 0, 0, 4, 0x00, 0};
    run("GET PERFORMANCE (nominal)", gp0, 12, 8 + 4 * 16);
    uint8_t rds[12] = {0xAD, 0, 0, 0, 0, 0, 0, 0x00, 0x08, 0x04, 0, 0};
    got = run("READ DISC STRUCTURE fmt 00", rds, 12, 0x804);
    if (got > 4) printf("  book type/ver=0x%02X size/maxrate=0x%02X layers=0x%02X\n", buf[4], buf[5], buf[6]);
    uint8_t rfc[10] = {0x23, 0, 0, 0, 0, 0, 0, 0x00, 0xFC, 0};
    run("READ FORMAT CAPACITIES", rfc, 10, 0xFC);

    hd_close_drive(D);
    return 0;
}
