/* net.c -- see net.h.
 *
 * Rules (eth/ofdm33_ethernet_lwip.md, M3):
 *   - lwIP raw API, NO_SYS = 1: every lwIP call is made from the main loop
 *     (net_init / net_idle / net_pump and the lwIP callbacks they trigger).
 *     The timer interrupt only counts ticks; it calls nothing in lwIP.
 *   - Link: the template calls eth_link_detect() (inside the interrupt!). On a
 *     cable re-plug that runs phy_setup_emacps() -> get_TI_phy_speed(), which
 *     sleeps 2 x 1 s and waits for autonegotiation: seconds without servicing
 *     the receiver DMAs. It is NOT used here. link_check() reads the PHY status
 *     once per second over MDIO (tens of us), never re-programs PHY or GEM, and
 *     only tells lwIP link up / down. The PHY renegotiates by itself; at the
 *     same speed as at boot (normal case: same PC / switch) traffic resumes.
 *     A different speed is reported ('# eth: ...') and needs an app restart.
 *   - err_cb only clears g_client: lwIP has already freed the pcb.
 *   - tcp_output() after every round of tcp_write(); writes are split at 65535.
 *   - net_send() puts a whole packet into the ring or drops it (net_dropped),
 *     it never waits.
 *   - The GIC is initialised once: both the TTC (XTimer_SetHandler) and GEM3
 *     (xemac_add) register through XSetupInterruptSystem(), which initialises
 *     the one XScuGic instance on the first call only. The app itself polls
 *     its DMAs and registers no interrupt.
 */
#include <string.h>
#include "net.h"
#include "xparameters.h"
#include "xil_types.h"
#include "xiltimer.h"
#include "xil_printf.h"
#include "xinterrupt_wrap.h"
#include "lwip/init.h"
#include "lwip/tcp.h"
#include "lwip/netif.h"
#include "netif/xadapter.h"
#include "netif/xemacpsif.h"

extern u32_t phyaddrforemac;          /* xadapter.c: PHY address found by xemac_add */

void tcp_fasttmr(void);
void tcp_slowtmr(void);

#ifndef XPAR_XEMACPS_0_BASEADDR
#  error "No GEM in xparameters.h: enable GEM3 + MDIO3 in the Vivado block design"
#endif
#define NET_EMAC_BASEADDR   XPAR_XEMACPS_0_BASEADDR        /* GEM3 0xFF0E0000 */

#define TICK_MS             50u        /* timer interrupt period              */
#define FAST_TICKS          5u         /* tcp_fasttmr every 250 ms            */
#define SLOW_TICKS          10u        /* tcp_slowtmr every 500 ms            */
#define LINK_TICKS          20u        /* link_check every 1 s                */
#define TICK_PROBE_MS       500u       /* no TTC tick by then -> poll XTime   */

#if (NET_RING_SIZE & (NET_RING_SIZE - 1u)) != 0
#  error "NET_RING_SIZE must be a power of two"
#endif
#define RMASK (NET_RING_SIZE - 1u)

/* ---------------- state --------------------------------------------------- */
static struct netif     g_netif;
static struct tcp_pcb  *g_listen;
static struct tcp_pcb  *g_client;      /* NULL = no PC connected */

static u8       g_ring[NET_RING_SIZE];
static uint32_t g_head, g_tail;        /* free-running byte counters: used = head - tail */
static uint32_t g_seq, g_dropped, g_sent;

static volatile uint32_t g_isr_ticks;  /* incremented by the timer interrupt only */
static uint32_t g_ticks_done;          /* ticks already handled in the main loop  */
static int      g_tick_poll;           /* 1 = no TTC tick: derive ticks from XTime */
static XTime    g_t_init, g_t_poll;
static int      g_up;                  /* net_init() succeeded */
static int      g_phy_link = -1;       /* last PHY link state, -1 = not read yet */
static u32      g_link_changes;

/* ---------------- time ---------------------------------------------------- */
static XTime now_ticks(void) { XTime t; XTime_GetTime(&t); return t; }

/* TODO-M4: for packet types 2/3/4 this is XTime converted to 8 kHz samples, so
 * the PC can only order them in time. It must become the SAME sample counter
 * as the dma_raw baseband stream (index of the first sample of each 4096-sample
 * tap packet), so that a frame can be located inside baseband.bin. */
uint64_t current_sample_counter(void)
{
    XTime t = now_ticks();
    const uint64_t cps = (uint64_t)COUNTS_PER_SECOND;
    return (t / cps) * 8000u + ((t % cps) * 8000u) / cps;
}

/* ---------------- timer interrupt: count only ----------------------------- */
static void tick_isr(void *ref, u32 event)
{
    (void)ref; (void)event;
    g_isr_ticks++;
}

/* ---------------- ring buffer (main loop only, no lock needed) ------------- */
static void ring_put(const void *src, uint32_t n)
{
    const u8 *s = (const u8 *)src;
    uint32_t off = g_head & RMASK, first = NET_RING_SIZE - off;
    if (first > n) first = n;
    memcpy(&g_ring[off], s, first);
    memcpy(&g_ring[0], s + first, n - first);
    g_head += n;
}
static uint32_t ring_peek(u8 **p)      /* contiguous bytes at the read side */
{
    uint32_t used = g_head - g_tail, off = g_tail & RMASK, n = NET_RING_SIZE - off;
    *p = &g_ring[off];
    return used < n ? used : n;
}

int net_send_sc(uint8_t type, const void *payload, uint32_t len, uint64_t sample_counter)
{
    pkt_hdr_t h;
    uint32_t seq = g_seq++;            /* used even when the packet is dropped */
    uint32_t need = (uint32_t)sizeof h + len;
    if (len > NET_RING_SIZE - sizeof h || NET_RING_SIZE - (g_head - g_tail) < need) {
        g_dropped++;
        return 0;
    }
    memcpy(h.magic, "OF33", 4);
    h.version = 1;
    h.type = type;
    h.flags = 0;
    h.seq = seq;
    h.length = len;
    h.sample_counter = sample_counter;
    ring_put(&h, sizeof h);
    if (len) ring_put(payload, len);
    g_sent++;
    return 1;
}

int net_send(uint8_t type, const void *payload, uint32_t len)
{
    return net_send_sc(type, payload, len, current_sample_counter());
}

/* ---------------- TCP callbacks ------------------------------------------- */
static void client_detach(struct tcp_pcb *pcb)
{
    tcp_arg(pcb, NULL);
    tcp_recv(pcb, NULL);
    tcp_err(pcb, NULL);
}

static void err_cb(void *arg, err_t err)
{
    (void)arg; (void)err;
    g_client = NULL;                   /* pcb already freed by lwIP: do not touch it */
}

static err_t recv_cb(void *arg, struct tcp_pcb *pcb, struct pbuf *p, err_t err)
{
    (void)arg; (void)err;
    if (p == NULL) {                   /* the PC closed the connection */
        client_detach(pcb);
        if (pcb == g_client) g_client = NULL;
        if (tcp_close(pcb) != ERR_OK) { tcp_abort(pcb); return ERR_ABRT; }
        return ERR_OK;
    }
    tcp_recved(pcb, p->tot_len);       /* M3: data from the PC is ignored */
    pbuf_free(p);
    return ERR_OK;
}

static err_t accept_cb(void *arg, struct tcp_pcb *pcb, err_t err)
{
    (void)arg;
    if (err != ERR_OK || pcb == NULL) return ERR_VAL;
    /* One client. A NEW connection replaces the old one: after a cable pull the
     * old pcb can stay "connected" for minutes (no keepalive), and refusing the
     * new connection would keep the PC out until it times out. */
    if (g_client != NULL) {
        struct tcp_pcb *old = g_client;
        client_detach(old);
        g_client = NULL;
        tcp_abort(old);
    }
    /* Start the new client at a packet boundary with live data: whatever is
     * still queued may begin in the middle of a packet the old client got
     * half of, and is old anyway. */
    g_tail = g_head;
    g_client = pcb;
    tcp_arg(pcb, NULL);
    tcp_err(pcb, err_cb);
    tcp_recv(pcb, recv_cb);
    tcp_nagle_disable(pcb);            /* small status packets: send at once */
    return ERR_OK;
}

/* ---------------- link (non-blocking, see top of file) ------------------- */
static void link_check(void)
{
    struct xemac_s *xemac = (struct xemac_s *)g_netif.state;
    if (xemac == NULL || xemac->state == NULL) return;
    XEmacPs *e = &((xemacpsif_s *)xemac->state)->emacps;
    u16 bmsr = 0, physts = 0;
    XEmacPs_PhyRead(e, phyaddrforemac, 1, &bmsr);       /* BMSR link bit latches low: */
    XEmacPs_PhyRead(e, phyaddrforemac, 1, &bmsr);       /* read twice for the state   */
    int up = (bmsr & 0x0004u) && (bmsr & 0x0020u);      /* link + autoneg complete    */
    if (up == g_phy_link) return;
    int first = (g_phy_link < 0);
    g_phy_link = up;
    if (first) return;                                  /* xemac_add already set it up */
    g_link_changes++;
    if (up) {
        XEmacPs_PhyRead(e, phyaddrforemac, 0x11, &physts); /* DP83867 PHYSTS [15:14] speed */
        unsigned sel = (physts >> 14) & 3u;
        unsigned mbps = sel == 2u ? 1000u : sel == 1u ? 100u : 10u;
        unsigned gem = XEmacPs_GetOperatingSpeed(e);
        netif_set_link_up(&g_netif);
        if (mbps != gem)
            xil_printf("# eth: link up at %u Mbps but GEM runs at %u Mbps: restart the app\r\n", mbps, gem);
        else
            xil_printf("# eth: link up (%u Mbps)\r\n", mbps);
    } else {
        netif_set_link_down(&g_netif);
        xil_printf("# eth: link down\r\n");
    }
}

/* ---------------- pump ---------------------------------------------------- */
void net_pump(void)
{
    if (g_client == NULL) return;
    int wrote = 0;
    u8 *ptr;
    uint32_t n;
    while ((n = ring_peek(&ptr)) > 0) {
        uint32_t room = tcp_sndbuf(g_client);
        if (n > room) n = room;
        if (n > 0xFFFFu) n = 0xFFFFu;          /* tcp_write takes a u16 length */
        if (n == 0) break;                     /* TCP buffer full: next time   */
        if (tcp_write(g_client, ptr, (u16_t)n, TCP_WRITE_FLAG_COPY) != ERR_OK) break;
        g_tail += n;
        wrote = 1;
    }
    if (wrote && g_client) tcp_output(g_client);
}

void net_idle(void)
{
    if (!g_up) return;

    /* timer ticks: from the TTC interrupt, or from XTime if no TTC tick ever came */
    uint32_t ticks;
    if (!g_tick_poll) {
        ticks = g_isr_ticks;
        if (ticks == 0 && (now_ticks() - g_t_init) > (XTime)COUNTS_PER_SECOND / 1000u * TICK_PROBE_MS) {
            g_tick_poll = 1;
            g_t_poll = now_ticks();
        }
    }
    if (g_tick_poll) {
        const XTime per = (XTime)COUNTS_PER_SECOND / 1000u * TICK_MS;
        XTime t = now_ticks();
        while (t - g_t_poll >= per) { g_t_poll += per; g_isr_ticks++; }
        ticks = g_isr_ticks;
    }
    while (g_ticks_done != ticks) {
        g_ticks_done++;
        if (g_ticks_done % FAST_TICKS == 0) tcp_fasttmr();
        if (g_ticks_done % SLOW_TICKS == 0) tcp_slowtmr();
        if (g_ticks_done % LINK_TICKS == 0) link_check();
    }

    xemacif_input(&g_netif);
    net_pump();
}

/* ---------------- init ---------------------------------------------------- */
int net_init(void)
{
    ip_addr_t ip, mask, gw;
    static unsigned char mac[6] = { 0x00, 0x0a, 0x35, 0x00, 0x01, 0x02 };

    /* 1. timer for lwIP (TTC through xiltimer; the first XSetupInterruptSystem
     *    call initialises the GIC) */
    XTimer_SetInterval(TICK_MS);
    XTimer_SetHandler(tick_isr, NULL, XINTERRUPT_DEFAULT_PRIORITY);
    g_t_init = now_ticks();

    /* 2. lwIP + GEM3 (registers the GEM interrupt on the same GIC instance) */
    IP4_ADDR(&ip,   192, 168,   1, 10);
    IP4_ADDR(&mask, 255, 255, 255,  0);
    IP4_ADDR(&gw,   192, 168,   1,  1);
    lwip_init();
    if (!xemac_add(&g_netif, &ip, &mask, &gw, mac, NET_EMAC_BASEADDR)) {
        xil_printf("net: xemac_add failed (GEM3)\r\n");
        return -1;
    }
    netif_set_default(&g_netif);
    netif_set_up(&g_netif);

    /* 3. listen */
    struct tcp_pcb *pcb = tcp_new_ip_type(IPADDR_TYPE_ANY);
    if (pcb == NULL) { xil_printf("net: tcp_new failed\r\n"); return -1; }
    if (tcp_bind(pcb, IP_ANY_TYPE, NET_PORT) != ERR_OK) {
        xil_printf("net: tcp_bind %d failed\r\n", NET_PORT);
        tcp_close(pcb);
        return -1;
    }
    g_listen = tcp_listen_with_backlog(pcb, 1);
    if (g_listen == NULL) { xil_printf("net: tcp_listen failed\r\n"); return -1; }
    tcp_accept(g_listen, accept_cb);
    g_up = 1;
    return 0;
}

/* ---------------- info ---------------------------------------------------- */
uint32_t net_dropped(void) { return g_dropped; }
uint32_t net_sent(void)    { return g_sent; }
uint32_t net_seq(void)     { return g_seq; }
int      net_client(void)  { return g_client != NULL; }
int      net_link_up(void) { return g_up && netif_is_link_up(&g_netif); }
uint32_t net_link_changes(void) { return g_link_changes; }
const char *net_tick_source(void) { return g_tick_poll ? "XTime (poll)" : "TTC"; }
