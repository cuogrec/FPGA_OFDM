/* stub for app_sim.c: types, register access, console */
#ifndef SIM_XIL_IO_H
#define SIM_XIL_IO_H
#include <stdint.h>
#include <stddef.h>
typedef uint8_t u8; typedef uint16_t u16; typedef uint32_t u32; typedef uint64_t u64;
typedef int8_t s8; typedef int16_t s16; typedef int32_t s32; typedef int64_t s64;
typedef uintptr_t UINTPTR;
u32  Xil_In32(UINTPTR a);
void Xil_Out32(UINTPTR a, u32 v);
int  sim_printf(const char *f, ...);
int  sim_putchar(int c);
void sim_usleep(unsigned long us);
unsigned long long sim_cnt(void);
#define printf  sim_printf
#define putchar sim_putchar
#define usleep  sim_usleep
#define main    app_main
#endif
