/* uart_io.c -- see uart_io.h. Main-loop only: nothing here is called from an
 * interrupt handler, and no interrupt handler prints, so no locking is needed. */
#include "uart_io.h"
#include "xparameters.h"
#include "xil_io.h"
#include "xuartps_hw.h"

#ifndef STDOUT_BASEADDRESS
#  define STDOUT_BASEADDRESS 0xFF000000u
#endif
#ifndef STDIN_BASEADDRESS
#  define STDIN_BASEADDRESS  STDOUT_BASEADDRESS
#endif

#define TXMASK (UART_TXBUF_SIZE - 1u)
#if (UART_TXBUF_SIZE & (UART_TXBUF_SIZE - 1u)) != 0
#  error "UART_TXBUF_SIZE must be a power of two"
#endif

static char txbuf[UART_TXBUF_SIZE];
static u32  tx_head, tx_tail;            /* free-running: used = head - tail */
static u32  tx_dropped;
static int  tx_blocking = 1;             /* start-up prints must not be lost */

static inline int fifo_full(void)
{
    return (Xil_In32(STDOUT_BASEADDRESS + XUARTPS_SR_OFFSET) & XUARTPS_SR_TXFULL) != 0;
}

void uart_tx_pump(void)
{
    while (tx_head != tx_tail && !fifo_full()) {
        Xil_Out32(STDOUT_BASEADDRESS + XUARTPS_FIFO_OFFSET, (u32)(u8)txbuf[tx_tail & TXMASK]);
        tx_tail++;
    }
}

void uart_tx_flush(void)
{
    while (tx_head != tx_tail) uart_tx_pump();
    while (!(Xil_In32(STDOUT_BASEADDRESS + XUARTPS_SR_OFFSET) & XUARTPS_SR_TXEMPTY)) ;
}

void uart_set_blocking(int on) { tx_blocking = on; }
u32  uart_dropped(void)        { return tx_dropped; }
u32  uart_tx_used(void)        { return tx_head - tx_tail; }

/* Replaces outbyte() for every caller in the program (linker: --wrap=outbyte). */
void __wrap_outbyte(char c)
{
    if (tx_head - tx_tail >= UART_TXBUF_SIZE) {
        if (!tx_blocking) { tx_dropped++; return; }
        while (tx_head - tx_tail >= UART_TXBUF_SIZE) uart_tx_pump();
    }
    txbuf[tx_head & TXMASK] = c;
    tx_head++;
}

int uart_rx_ready(void)
{
    return (Xil_In32(STDIN_BASEADDRESS + XUARTPS_SR_OFFSET) & XUARTPS_SR_RXEMPTY) == 0;
}

char uart_rx_get(void)
{
    return (char)Xil_In32(STDIN_BASEADDRESS + XUARTPS_FIFO_OFFSET);
}
