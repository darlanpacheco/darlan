/**
 ******************************************************************************
 * Xenia : Xbox 360 Emulator Research Project                                 *
 ******************************************************************************
 * Copyright 2013 Ben Vanik. All rights reserved.                             *
 * Released under the BSD license - see LICENSE in the root for more details. *
 ******************************************************************************
 */

#ifndef XENIA_CPU_COMPILER_COMPILER_PASSES_H_
#define XENIA_CPU_COMPILER_COMPILER_PASSES_H_

#include "xenia/cpu/compiler_passes/conditional_group_pass.h"
#include "xenia/cpu/compiler_passes/conditional_group_subpass.h"
#include "xenia/cpu/compiler_passes/constant_propagation_pass.h"
#include "xenia/cpu/compiler_passes/context_promotion_pass.h"
#include "xenia/cpu/compiler_passes/control_flow_analysis_pass.h"
#include "xenia/cpu/compiler_passes/control_flow_simplification_pass.h"
#include "xenia/cpu/compiler_passes/data_flow_analysis_pass.h"
#include "xenia/cpu/compiler_passes/dead_code_elimination_pass.h"
#include "xenia/cpu/compiler_passes/dead_cr_store_elimination_pass.h"
#include "xenia/cpu/compiler_passes/finalization_pass.h"
#include "xenia/cpu/compiler_passes/memory_sequence_combination_pass.h"
#include "xenia/cpu/compiler_passes/preempt_check_injection_pass.h"
#include "xenia/cpu/compiler_passes/register_allocation_pass.h"
#include "xenia/cpu/compiler_passes/simplification_pass.h"
#include "xenia/cpu/compiler_passes/validation_pass.h"
#include "xenia/cpu/compiler_passes/value_reduction_pass.h"

#endif  // XENIA_CPU_COMPILER_COMPILER_PASSES_H_
