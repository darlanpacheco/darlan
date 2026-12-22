
#ifndef _PeakFinder_H_
#define _PeakFinder_H_

namespace soundtouch
{

class PeakFinder
{
protected:
    int minPos, maxPos;

    double calcMassCenter(const float *data,
                         int firstPos,
                         int lastPos
                         ) const;

    int   findCrossingLevel(const float *data,
                            float level,
                            int peakpos,
                            int direction
                            ) const;

    int findTop(const float *data, int peakpos) const;


    int   findGround(const float *data,
                     int peakpos,
                     int direction
                     ) const;

    double getPeakCenter(const float *data, int peakpos) const;

public:
    PeakFinder();

    double detectPeak(const float *data,
                     int minPos,
                     int maxPos
                     );
};

}

#endif
