
#include "FreeSurroundDecoder.h"

#include <algorithm>
#include <cmath>

static constexpr float pi = 3.141592654f;
static constexpr float epsilon = 0.000001f;

template<typename T>
static inline T sqr(T x)
{
  return x * x;
}

template<typename T>
static inline T clamp1(T x)
{
  return std::clamp(x, static_cast<T>(-1), static_cast<T>(1));
}

template<typename T>
static inline T sign(T x)
{
  return x < static_cast<T>(0) ? static_cast<T>(-1) : (x > static_cast<T>(0) ? static_cast<T>(1) : static_cast<T>(0));
}

static inline double amplitude(const std::complex<double>& x)
{
  return sqrt(sqr(x.real()) + sqr(x.imag()));
}
static inline double phase(const std::complex<double>& x)
{
  return atan2(x.imag(), x.real());
}
static inline std::complex<double> polar(double a, double p)
{
  return std::complex<double>(a * std::cos(p), a * std::sin(p));
}

static inline double edgedistance(double a)
{
  return std::min(std::sqrt(1 + sqr(std::tan(a))), std::sqrt(1 + sqr(1 / std::tan(a))));
}

static void transform_decode(double a, double p, double& x, double& y);

static void transform_circular_wrap(double& x, double& y, double refangle);

static void transform_focus(double& x, double& y, double focus);

int FreeSurroundDecoder::MapToGrid(double& x)
{
  const double gp = ((x + 1) * 0.5) * (grid_res - 1);
  const double i = std::min(static_cast<double>(grid_res - 2), std::floor(gp));
  x = gp - i;
  return static_cast<int>(i);
}

FreeSurroundDecoder::FreeSurroundDecoder(ChannelSetup setup, unsigned blocksize)
  : cmap(s_channel_maps[static_cast<size_t>(setup)])
{
  N = blocksize;
  C = static_cast<unsigned>(cmap.luts.size());
  wnd.resize(blocksize);
  lt.resize(blocksize);
  rt.resize(blocksize);
  dst.resize(blocksize);
  lf.resize(blocksize / 2 + 1);
  rf.resize(blocksize / 2 + 1);

  forward = kiss_fftr_alloc(blocksize, 0, 0, 0);
  inverse = kiss_fftr_alloc(blocksize, 1, 0, 0);

  inbuf.resize(3 * N);
  outbuf.resize((N + N / 2) * C);
  signal.resize(C, std::vector<cplx>(N));

  for (unsigned k = 0; k < N; k++)
    wnd[k] = sqrt(0.5 * (1 - cos(2 * pi * k / N)) / N);

  SetCircularWrap(90);
  SetShift(0);
  SetDepth(1);
  SetFocus(0);
  SetCenterImage(1);
  SetFrontSeparation(1);
  SetRearSeparation(1);
  SetLowCutoff(40.0f / 22050.0f);
  SetHighCutoff(90.0f / 22050.0f);
  SetBassRedirection(false);
}

FreeSurroundDecoder::~FreeSurroundDecoder()
{
  kiss_fftr_free(forward);
  kiss_fftr_free(inverse);
}

float* FreeSurroundDecoder::Decode(float* input)
{
  memcpy(&inbuf[N], &input[0], 8 * N);
  BufferedDecode(&inbuf[0]);
  BufferedDecode(&inbuf[N]);
  memcpy(&inbuf[0], &inbuf[2 * N], 4 * N);
  buffer_empty = false;
  return &outbuf[0];
}

void FreeSurroundDecoder::Flush()
{
  memset(&outbuf[0], 0, outbuf.size() * 4);
  memset(&inbuf[0], 0, inbuf.size() * 4);
  buffer_empty = true;
}

unsigned FreeSurroundDecoder::GetSamplesBuffered()
{
  return buffer_empty ? 0 : N / 2;
}

void FreeSurroundDecoder::SetCircularWrap(float v)
{
  circular_wrap = v;
}
void FreeSurroundDecoder::SetShift(float v)
{
  shift = v;
}
void FreeSurroundDecoder::SetDepth(float v)
{
  depth = v;
}
void FreeSurroundDecoder::SetFocus(float v)
{
  focus = v;
}
void FreeSurroundDecoder::SetCenterImage(float v)
{
  center_image = v;
}
void FreeSurroundDecoder::SetFrontSeparation(float v)
{
  front_separation = v;
}
void FreeSurroundDecoder::SetRearSeparation(float v)
{
  rear_separation = v;
}
void FreeSurroundDecoder::SetLowCutoff(float v)
{
  lo_cut = v * (N / 2);
}
void FreeSurroundDecoder::SetHighCutoff(float v)
{
  hi_cut = v * (N / 2);
}
void FreeSurroundDecoder::SetBassRedirection(bool v)
{
  use_lfe = v;
}

void FreeSurroundDecoder::BufferedDecode(float* input)
{
  for (unsigned k = 0; k < N; k++)
  {
    lt[k] = wnd[k] * input[k * 2 + 0];
    rt[k] = wnd[k] * input[k * 2 + 1];
  }

  kiss_fftr(forward, &lt[0], (kiss_fft_cpx*)&lf[0]);
  kiss_fftr(forward, &rt[0], (kiss_fft_cpx*)&rf[0]);

  for (unsigned f = 1; f < N / 2; f++)
  {
    double ampL = amplitude(lf[f]), ampR = amplitude(rf[f]);
    double phaseL = phase(lf[f]), phaseR = phase(rf[f]);
    double ampDiff = clamp1((ampL + ampR < epsilon) ? 0 : (ampR - ampL) / (ampR + ampL));
    double phaseDiff = abs(phaseL - phaseR);
    if (phaseDiff > pi)
      phaseDiff = 2 * pi - phaseDiff;

    double x, y;
    transform_decode(ampDiff, phaseDiff, x, y);
    transform_circular_wrap(x, y, circular_wrap);
    y = clamp1(y - shift);
    y = clamp1(1 - (1 - y) * depth);
    transform_focus(x, y, focus);
    x = clamp1(x * (front_separation * (1 + y) / 2 + rear_separation * (1 - y) / 2));

    double amp_total = sqrt(ampL * ampL + ampR * ampR);
    double phase_of[] = {phaseL, atan2(lf[f].imag() + rf[f].imag(), lf[f].real() + rf[f].real()), phaseR};
    int p = MapToGrid(x), q = MapToGrid(y);
    for (unsigned c = 0; c < C - 1; c++)
    {
      const auto& a = cmap.luts[c];
      signal[c][f] = polar(amp_total * ((1 - x) * (1 - y) * a[q][p] + x * (1 - y) * a[q][p + 1] +
                                        (1 - x) * y * a[q + 1][p] + x * y * a[q + 1][p + 1]),
                           phase_of[1 + (int)sign(cmap.xsf[c])]);
    }

    if (use_lfe && f < hi_cut)
    {
      double lfe_level = f < lo_cut ? 1 : 0.5 * (1 + cos(pi * (f - lo_cut) / (hi_cut - lo_cut)));
      signal[C - 1][f] = lfe_level * polar(amp_total, phase_of[1]);
      for (unsigned c = 0; c < C - 1; c++)
        signal[c][f] *= (1 - lfe_level);
    }
  }

  memmove(&outbuf[0], &outbuf[C * N / 2], N * C * 4);
  memset(&outbuf[C * N], 0, C * 4 * N / 2);
  for (unsigned c = 0; c < C; c++)
  {
    kiss_fftri(inverse, (kiss_fft_cpx*)&signal[c][0], &dst[0]);
    for (unsigned k = 0; k < N; k++)
      outbuf[C * (k + N / 2) + c] = static_cast<float>(outbuf[C * (k + N / 2) + c] + (wnd[k] * dst[k]));
  }
}

void transform_decode(double a, double p, double& x, double& y)
{
  x = clamp1(1.0047 * a + 0.46804 * a * p * p * p - 0.2042 * a * p * p * p * p +
             0.0080586 * a * p * p * p * p * p * p * p - 0.0001526 * a * p * p * p * p * p * p * p * p * p * p -
             0.073512 * a * a * a * p - 0.2499 * a * a * a * p * p * p * p +
             0.016932 * a * a * a * p * p * p * p * p * p * p -
             0.00027707 * a * a * a * p * p * p * p * p * p * p * p * p * p +
             0.048105 * a * a * a * a * a * p * p * p * p * p * p * p -
             0.0065947 * a * a * a * a * a * p * p * p * p * p * p * p * p * p * p +
             0.0016006 * a * a * a * a * a * p * p * p * p * p * p * p * p * p * p * p -
             0.0071132 * a * a * a * a * a * a * a * p * p * p * p * p * p * p * p * p +
             0.0022336 * a * a * a * a * a * a * a * p * p * p * p * p * p * p * p * p * p * p -
             0.0004804 * a * a * a * a * a * a * a * p * p * p * p * p * p * p * p * p * p * p * p);
  y = clamp1(0.98592 - 0.62237 * p + 0.077875 * p * p - 0.0026929 * p * p * p * p * p + 0.4971 * a * a * p -
             0.00032124 * a * a * p * p * p * p * p * p +
             9.2491e-006 * a * a * a * a * p * p * p * p * p * p * p * p * p * p +
             0.051549 * a * a * a * a * a * a * a * a + 1.0727e-014 * a * a * a * a * a * a * a * a * a * a);
}

void transform_circular_wrap(double& x, double& y, double refangle)
{
  if (refangle == 90)
    return;
  refangle = refangle * pi / 180;
  double baseangle = 90 * pi / 180;
  double ang = atan2(x, y), len = sqrt(x * x + y * y);
  len = len / edgedistance(ang);
  if (abs(ang) < baseangle / 2)
    ang *= refangle / baseangle;
  else
    ang = pi - (-(((refangle - 2 * pi) * (pi - abs(ang)) * sign(ang)) / (2 * pi - baseangle)));
  len = len * edgedistance(ang);
  x = clamp1(sin(ang) * len);
  y = clamp1(cos(ang) * len);
}

void transform_focus(double& x, double& y, double focus)
{
  if (focus == 0)
    return;
  double ang = atan2(x, y), len = clamp1(sqrt(x * x + y * y) / edgedistance(ang));
  len = focus > 0 ? 1 - pow(1 - len, 1 + focus * 20) : pow(len, 1 - focus * 20);
  len = len * edgedistance(ang);
  x = clamp1(sin(ang) * len);
  y = clamp1(cos(ang) * len);
}
