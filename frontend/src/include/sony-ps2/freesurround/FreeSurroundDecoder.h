
#pragma once

#include "kiss_fftr.h"

#include <array>
#include <cmath>
#include <complex>
#include <span>
#include <vector>

class FreeSurroundDecoder
{
public:
  enum class ChannelSetup
  {
    Stereo,
    Surround41,
    Surround51,
    Surround71,
    Legacy,
    MaxCount
  };

  static constexpr int grid_res = 21;
  using LUT = const float (*)[grid_res];

  FreeSurroundDecoder(ChannelSetup setup = ChannelSetup::Surround51, unsigned blocksize = 4096);
  ~FreeSurroundDecoder();

  float* Decode(float* input);

  void Flush();


  void SetCircularWrap(float v);

  void SetShift(float v);

  void SetDepth(float v);

  void SetFocus(float v);


  void SetCenterImage(float v);

  void SetFrontSeparation(float v);

  void SetRearSeparation(float v);


  void SetBassRedirection(bool v);

  void SetLowCutoff(float v);

  void SetHighCutoff(float v);


  unsigned GetSamplesBuffered();

private:
  using cplx = std::complex<double>;

  struct ChannelMap
  {
    std::span<const LUT> luts;
    const float* xsf;
  };

  static const std::array<ChannelMap, static_cast<size_t>(ChannelSetup::MaxCount)> s_channel_maps;

  void BufferedDecode(float* input);

  static int MapToGrid(double& x);

  const ChannelMap& cmap;
  unsigned N, C;

  float circular_wrap;
  float shift;
  float depth;
  float focus;
  float center_image;
  float front_separation;
  float rear_separation;
  float lo_cut, hi_cut;
  bool use_lfe;

  std::vector<double> lt, rt, dst;
  std::vector<cplx> lf, rf;
  kiss_fftr_cfg forward = nullptr;
  kiss_fftr_cfg inverse = nullptr;

  bool buffer_empty = true;
  std::vector<float> inbuf;
  std::vector<float> outbuf;
  std::vector<double> wnd;
  std::vector<std::vector<cplx>> signal;
};
