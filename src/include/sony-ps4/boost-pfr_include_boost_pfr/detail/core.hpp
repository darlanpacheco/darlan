
#ifndef BOOST_PFR_DETAIL_CORE_HPP
#define BOOST_PFR_DETAIL_CORE_HPP
#pragma once

#include <boost-pfr_include_boost_pfr/detail/config.hpp>

#if BOOST_PFR_USE_CPP26_REFLECTION
#include <boost/pfr/detail/core26_reflection.hpp>
#elif BOOST_PFR_USE_CPP26
#include <boost/pfr/detail/core26.hpp>
#elif BOOST_PFR_USE_CPP17
#   include <boost-pfr_include_boost_pfr/detail/core17.hpp>
#elif BOOST_PFR_USE_LOOPHOLE
#   include <boost/pfr/detail/core14_loophole.hpp>
#else
#   include <boost/pfr/detail/core14_classic.hpp>
#endif

#endif
