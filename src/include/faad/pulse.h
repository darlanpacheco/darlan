
#ifndef __PULSE_H__
#define __PULSE_H__

#ifdef __cplusplus
extern "C" {
#endif

uint8_t pulse_decode(ic_stream *ics, int16_t *spec_coef, uint16_t framelen);

#ifdef __cplusplus
}
#endif
#endif
