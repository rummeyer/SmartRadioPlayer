// stb_vorbis.c bleibt unverändert, wie heruntergeladen (v1.25); hier nur eingebunden und ohne Datei-API übersetzt.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#define STB_VORBIS_NO_PULLDATA_API
#define STB_VORBIS_NO_INTEGER_CONVERSION
// Die Angaben zum Song liest die App selbst; hier könnte ein kaputter Strom damit 2 GB Speicher anfordern.
#define STB_VORBIS_NO_COMMENTS
#include "stb_vorbis.c"
#pragma clang diagnostic pop

#include "StbVorbis.h"

SRPVorbis *srp_vorbis_open(const unsigned char *pages, int length) {
    int used = 0, error = 0;
    return (SRPVorbis *)stb_vorbis_open_pushdata(pages, length, &used, &error, NULL);
}

int srp_vorbis_channels(const SRPVorbis *vorbis) { return ((const stb_vorbis *)vorbis)->channels; }

int srp_vorbis_decode(SRPVorbis *vorbis, const unsigned char *pages, int length,
                      float *output, int capacity, int *frames) {
    int channels = 0, samples = 0;
    float **buffers = NULL;
    int used = stb_vorbis_decode_frame_pushdata((stb_vorbis *)vorbis, pages, length, &channels, &buffers, &samples);
    if (samples > capacity) samples = capacity;
    for (int i = 0; i < samples; i++)
        for (int c = 0; c < channels; c++) output[i * channels + c] = buffers[c][i];
    *frames = samples;
    return used;
}

void srp_vorbis_close(SRPVorbis *vorbis) { stb_vorbis_close((stb_vorbis *)vorbis); }
