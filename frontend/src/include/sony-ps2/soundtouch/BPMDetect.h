
#ifndef _BPMDetect_H_
#define _BPMDetect_H_

#include <vector>
#include "STTypes.h"
#include "FIFOSampleBuffer.h"

namespace soundtouch
{

    #define MIN_BPM 45

    #define MAX_BPM_RANGE 200

    #define MAX_BPM_VALID 190


    typedef struct
    {
        float pos;
        float strength;
    } BEAT;


    class IIR2_filter
    {
        double coeffs[5];
        double prev[5];

    public:
        IIR2_filter(const double *lpf_coeffs);
        float update(float x);
    };


    class BPMDetect
    {
    protected:
        float *xcorr;

        int decimateCount;

        soundtouch::LONG_SAMPLETYPE decimateSum;

        int decimateBy;

        int windowLen;

        int channels;

        int sampleRate;

        int windowStart;

        float *hamw;
        float *hamw2;

        int pos;
        int peakPos;
        int beatcorr_ringbuffpos;
        int init_scaler;
        float peakVal;
        float *beatcorr_ringbuff;

        soundtouch::FIFOSampleBuffer *buffer;

        std::vector<BEAT> beats;

        IIR2_filter beat_lpf;

        void updateXCorr(int process_samples
        );

        int decimate(soundtouch::SAMPLETYPE *dest,
            const soundtouch::SAMPLETYPE *src,
            int numsamples
        );

        void calcEnvelope(soundtouch::SAMPLETYPE *samples,
            int numsamples
        );

        void removeBias();

        void updateBeatPos(int process_samples);


    public:
        BPMDetect(int numChannels,
            int sampleRate
        );

        virtual ~BPMDetect();

        void inputSamples(const soundtouch::SAMPLETYPE *samples,
            int numSamples
        );

        float getBpm();

        int getBeats(float *pos, float *strength, int max_num);
    };
}
#endif
