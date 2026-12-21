// Schmale Hülle um stb_vorbis (Sean Barrett, Public Domain/MIT, in stb_vorbis.c): iOS hat keinen Vorbis-Decoder.
#ifndef SRP_STB_VORBIS_H
#define SRP_STB_VORBIS_H

typedef struct SRPVorbis SRPVorbis;

/// Öffnet den Decoder mit den Ogg-Seiten der drei Vorbis-Köpfe; NULL, wenn sie nicht stimmen.
SRPVorbis *srp_vorbis_open(const unsigned char *pages, int length);
int srp_vorbis_channels(const SRPVorbis *vorbis);
unsigned int srp_vorbis_rate(const SRPVorbis *vorbis);
/// Dekodiert aus den Ogg-Seiten ein Paket nach `output` (Float, verschachtelt, höchstens `capacity` Frames).
/// Gibt die gelesenen Bytes zurück (0: mehr Daten nötig) und in `frames` die Zahl der Frames.
int srp_vorbis_decode(SRPVorbis *vorbis, const unsigned char *pages, int length,
                      float *output, int capacity, int *frames);
void srp_vorbis_close(SRPVorbis *vorbis);

#endif
