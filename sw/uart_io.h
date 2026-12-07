/* uart_io.h -- buffered, non-blocking UART for the ofdm33_eth superloop.
 *
 * EVERY byte written to stdout (printf, putchar, xil_printf, print, and the
 * messages of the BSP / lwIP driver) goes through outbyte(). The app is linked
 * with  -Wl,--wrap=outbyte,  so those calls land in __wrap_outbyte() below and
 * are queued in a 64 KB ring; uart_tx_pump() moves bytes from the ring into the
 * UART TX FIFO without ever waiting. One queue = the order of the lines on the
 * terminal is exactly the order of the printf calls.
 *
 * When the ring is full:
 *   blocking mode on  (start-up and the blocking commands n/l/m/d): wait until
 *                     the UART has made room (old behaviour, nothing is lost);
 *   blocking mode off (superloop: menu and 'g'): the byte is dropped and
 *                     counted (uart_dropped()); the receiver never waits.
 */
#ifndef UART_IO_H
#define UART_IO_H

#include "xil_types.h"

#define UART_TXBUF_SIZE   (64u * 1024u)       /* power of two */

void uart_tx_pump(void);            /* non-blocking: fill the TX FIFO from the ring   */
void uart_tx_flush(void);           /* blocking: wait until ring and FIFO are empty   */
void uart_set_blocking(int on);     /* behaviour when the ring is full (see above)    */
u32  uart_dropped(void);            /* bytes dropped since boot                       */
u32  uart_tx_used(void);            /* bytes waiting in the ring                      */

int  uart_rx_ready(void);           /* a received byte is waiting                     */
char uart_rx_get(void);             /* read it (call only after uart_rx_ready())      */

#endif
