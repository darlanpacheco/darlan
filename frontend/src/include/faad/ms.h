
#ifndef __MS_H__
#define __MS_H__

#ifdef __cplusplus
extern "C" {
#endif

void ms_decode(ic_stream *ics, ic_stream *icsr, real_t *l_spec, real_t *r_spec,
               uint16_t frame_len);

#ifdef __cplusplus
}
#endif
#endif
