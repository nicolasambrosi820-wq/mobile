#ifndef POLISH_H
#define POLISH_H
#include <stdint.h>
/// Pulisce la foto di una tessera, sul posto. RGBA a 8 bit, w*4 byte per riga. 0 = riuscito.
int polish_card(uint8_t *px, int w, int h);
/// Copre un riquadro (per esempio il numero di una carta) continuando lo sfondo che c'è intorno.
void cover_box(uint8_t *px, int w, int h, int x, int y, int bw, int bh);
#endif
