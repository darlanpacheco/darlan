#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include <cpuinfo.h>
#include <x86/cpuid.h>

#if CPUINFO_ARCH_X86
#ifdef _MSC_VER
#pragma pack(push, 2)
#endif
struct fxsave_region {
	uint16_t fpu_control_word;
	uint16_t fpu_status_word;
	uint16_t fpu_tag_word;
	uint16_t fpu_opcode;
	uint32_t fpu_instruction_pointer_offset;
	uint32_t fpu_instruction_pointer_selector;
	uint32_t fpu_operand_pointer_offset;
	uint32_t fpu_operand_pointer_selector;
	uint32_t mxcsr_state;
	uint32_t mxcsr_mask;
	uint64_t fpu_registers[8 * 2];
	uint64_t xmm_registers[8 * 2];
	uint64_t padding[28];
}
#ifndef _MSC_VER
__attribute__((__aligned__(16), __packed__))
#endif
;
#ifdef _MSC_VER
#pragma pack(pop, 2)
#endif
#endif

struct cpuinfo_x86_isa cpuinfo_x86_detect_isa(
	const struct cpuid_regs basic_info,
	const struct cpuid_regs extended_info,
	uint32_t max_base_index,
	uint32_t max_extended_index,
	enum cpuinfo_vendor vendor,
	enum cpuinfo_uarch uarch) {
	struct cpuinfo_x86_isa isa = {0};

	const struct cpuid_regs structured_feature_info0 =
		(max_base_index >= 7) ? cpuidex(7, 0) : (struct cpuid_regs){0, 0, 0, 0};
	const struct cpuid_regs structured_feature_info1 =
		(max_base_index >= 7) ? cpuidex(7, 1) : (struct cpuid_regs){0, 0, 0, 0};
	const struct cpuid_regs structured_feature_info2 =
		(max_base_index >= 7) ? cpuidex(0x24, 0) : (struct cpuid_regs){0, 0, 0, 0};

	const uint32_t processor_capacity_info_index = UINT32_C(0x80000008);
	const struct cpuid_regs processor_capacity_info = (max_extended_index >= processor_capacity_info_index)
		? cpuid(processor_capacity_info_index)
		: (struct cpuid_regs){0, 0, 0, 0};

	bool avx_regs = false, avx512_regs = false, mpx_regs = false;
	const uint32_t osxsave_mask = UINT32_C(0x0C000000);
	if ((basic_info.ecx & osxsave_mask) == osxsave_mask) {
		uint64_t xcr0_valid_bits = 0;
		if (max_base_index >= 0xD) {
			const struct cpuid_regs regs = cpuidex(0xD, 0);
			xcr0_valid_bits = ((uint64_t)regs.edx << 32) | regs.eax;
		}

		const uint64_t xfeature_enabled_mask = xgetbv(0);

		const uint64_t avx_regs_mask = UINT64_C(0x0000000000000006);
		if ((xcr0_valid_bits & avx_regs_mask) == avx_regs_mask) {
			avx_regs = (xfeature_enabled_mask & avx_regs_mask) == avx_regs_mask;
		}

		const uint64_t avx512_regs_mask = UINT64_C(0x00000000000000E6);
		if ((xcr0_valid_bits & avx512_regs_mask) == avx512_regs_mask) {
			avx512_regs = (xfeature_enabled_mask & avx512_regs_mask) == avx512_regs_mask;
		}

		const uint64_t mpx_regs_mask = UINT64_C(0x0000000000000018);
		if ((xcr0_valid_bits & mpx_regs_mask) == mpx_regs_mask) {
			mpx_regs = (xfeature_enabled_mask & mpx_regs_mask) == mpx_regs_mask;
		}
	}

#if CPUINFO_ARCH_X86
	isa.rdtsc = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x00000010));
#endif

	isa.sysenter = !!(basic_info.edx & UINT32_C(0x00000800));

#if CPUINFO_ARCH_X86
	isa.syscall = !!(extended_info.edx & UINT32_C(0x00000800));
#endif

	isa.msr = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x00000020));

	isa.clzero = !!(processor_capacity_info.ebx & UINT32_C(0x00000001));

	isa.clflush = !!(basic_info.edx & UINT32_C(0x00080000));

	isa.clflushopt = !!(structured_feature_info0.ebx & UINT32_C(0x00800000));

	isa.mwait = !!(basic_info.ecx & UINT32_C(0x00000008));

	isa.mwaitx = !!(extended_info.ecx & UINT32_C(0x20000000));

	switch (vendor) {
#if CPUINFO_ARCH_X86
		case cpuinfo_vendor_cyrix:
		case cpuinfo_vendor_nsc:
			isa.emmx = !!(extended_info.edx & UINT32_C(0x01000000));
			break;
#endif
		default:
			isa.fxsave = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x01000000));
			break;
	}

	isa.xsave = !!(basic_info.ecx & UINT32_C(0x04000000));

#if CPUINFO_ARCH_X86
	isa.fpu = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x00000001));

	isa.mmx = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x00800000));

	isa.mmx_plus = !!((basic_info.edx & UINT32_C(0x02000000)) | (extended_info.edx & UINT32_C(0x00400000)));
#endif

	isa.three_d_now = !!(extended_info.edx & UINT32_C(0x80000000));

	isa.three_d_now_plus = !!(extended_info.edx & UINT32_C(0x40000000));

#if CPUINFO_ARCH_X86
	isa.three_d_now_geode = isa.three_d_now_plus && (uarch == cpuinfo_uarch_geode);
#endif

	switch (vendor) {
		case cpuinfo_vendor_intel:
			break;
		case cpuinfo_vendor_amd:
		case cpuinfo_vendor_hygon:
			isa.prefetch =
				!!((extended_info.ecx & UINT32_C(0x00000100)) |
				   (extended_info.edx & UINT32_C(0xE0000000)));
			break;
		default:
			isa.prefetch = !!(extended_info.edx & UINT32_C(0xC0000000));
			break;
	}

	switch (vendor) {
		case cpuinfo_vendor_amd:
		case cpuinfo_vendor_hygon:
			isa.prefetchw =
				!!((extended_info.ecx & UINT32_C(0x00000100)) |
				   (extended_info.edx & UINT32_C(0xE0000000)));
			break;
		default:
			isa.prefetchw =
				!!((extended_info.ecx & UINT32_C(0x00000100)) |
				   (extended_info.edx & UINT32_C(0xC0000000)));
			break;
	}

	isa.prefetchwt1 = !!(structured_feature_info0.ecx & UINT32_C(0x00000001));

#if CPUINFO_ARCH_X86
	isa.sse = !!(basic_info.edx & UINT32_C(0x02000000));

	isa.sse2 = !!(basic_info.edx & UINT32_C(0x04000000));
#endif

	isa.sse3 = !!(basic_info.ecx & UINT32_C(0x00000001));

#if CPUINFO_ARCH_X86
	if (isa.sse3) {
		isa.daz = true;
	} else {
		if (isa.sse && isa.fxsave) {
			struct fxsave_region region = {0};
#ifdef _MSC_VER
			_fxsave(&region);
#else
			__asm__ __volatile__("fxsave %[region];" : [region] "+m"(region));
#endif

			isa.daz = !!(region.mxcsr_mask & UINT32_C(0x00000040));
		}
	}
#endif

	isa.ssse3 = !!(basic_info.ecx & UINT32_C(0x0000200));

	isa.sse4_1 = !!(basic_info.ecx & UINT32_C(0x00080000));

	isa.sse4_2 = !!(basic_info.ecx & UINT32_C(0x00100000));

	isa.sse4a = !!(extended_info.ecx & UINT32_C(0x00000040));

	isa.misaligned_sse = !!(extended_info.ecx & UINT32_C(0x00000080));

	isa.avx = avx_regs && !!(basic_info.ecx & UINT32_C(0x10000000));

	isa.fma3 = avx_regs && !!(basic_info.ecx & UINT32_C(0x00001000));

	isa.fma4 = avx_regs && !!(extended_info.ecx & UINT32_C(0x00010000));

	isa.xop = avx_regs && !!(extended_info.ecx & UINT32_C(0x00000800));

	isa.f16c = avx_regs && !!(basic_info.ecx & UINT32_C(0x20000000));

	isa.avx2 = avx_regs && !!(structured_feature_info0.ebx & UINT32_C(0x00000020));

	isa.avx512f = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x00010000));

	isa.avx10_1 = avx512_regs && !!(structured_feature_info1.edx & UINT32_C(0x00080000));

	isa.avx10_2 = ((structured_feature_info2.ebx & UINT32_C(0x000000FF)) >= 2) && isa.avx10_1;

	isa.avx512pf = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x04000000));

	isa.avx512er = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x08000000));

	isa.avx512cd = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x10000000));

	isa.avx512dq = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x00020000));

	isa.avx512bw = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x40000000));

	isa.avx512vl = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x80000000));

	isa.avx512ifma = avx512_regs && !!(structured_feature_info0.ebx & UINT32_C(0x00200000));

	isa.avx512vbmi = avx512_regs && !!(structured_feature_info0.ecx & UINT32_C(0x00000002));

	isa.avx512vbmi2 = avx512_regs && !!(structured_feature_info0.ecx & UINT32_C(0x00000040));

	isa.avx512bitalg = avx512_regs && !!(structured_feature_info0.ecx & UINT32_C(0x00001000));

	isa.avx512vpopcntdq = avx512_regs && !!(structured_feature_info0.ecx & UINT32_C(0x00004000));

	isa.avx512vnni = avx512_regs && !!(structured_feature_info0.ecx & UINT32_C(0x00000800));

	isa.avx512_4vnniw = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x00000004));

	isa.avx512_4fmaps = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x00000008));

	isa.avx512vp2intersect = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x00000100));

	isa.avx512fp16 = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x00800000));

	isa.avxvnni = avx_regs && !!(structured_feature_info1.eax & UINT32_C(0x00000010));

	isa.avx512bf16 = avx512_regs && !!(structured_feature_info1.eax & UINT32_C(0x00000020));

	isa.amx_bf16 = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x00400000));

	isa.amx_tile = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x01000000));

	isa.amx_int8 = avx512_regs && !!(structured_feature_info0.edx & UINT32_C(0x02000000));

	isa.amx_fp16 = avx512_regs && !!(structured_feature_info1.eax & UINT32_C(0x00200000));

	isa.avx_vnni_int8 = avx_regs && !!(structured_feature_info1.edx & UINT32_C(0x00000010));

	isa.avx_vnni_int16 = avx_regs && !!(structured_feature_info1.edx & UINT32_C(0x00000400));

	isa.avx_ne_convert = avx_regs && !!(structured_feature_info1.edx & UINT32_C(0x00000020));

	isa.hle = !!(structured_feature_info0.ebx & UINT32_C(0x00000010));

	isa.rtm = !!(structured_feature_info0.ebx & UINT32_C(0x00000800));

	isa.xtest = isa.hle || isa.rtm;

	isa.mpx = mpx_regs && !!(structured_feature_info0.ebx & UINT32_C(0x00004000));

#if CPUINFO_ARCH_X86
	isa.cmov = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x00008000));

	isa.cmpxchg8b = !!((basic_info.edx | extended_info.edx) & UINT32_C(0x00000100));
#endif

	isa.cmpxchg16b = !!(basic_info.ecx & UINT32_C(0x00002000));

	isa.clwb = !!(structured_feature_info0.ebx & UINT32_C(0x01000000));

	isa.movbe = !!(basic_info.ecx & UINT32_C(0x00400000));

#if CPUINFO_ARCH_X86_64
	isa.lahf_sahf = !!(extended_info.ecx & UINT32_C(0x00000001));
#endif

	isa.fs_gs_base = !!(structured_feature_info0.ebx & UINT32_C(0x00000001));

	isa.lzcnt = !!(extended_info.ecx & UINT32_C(0x00000020));

	isa.popcnt = !!(basic_info.ecx & UINT32_C(0x00800000));

	isa.tbm = !!(extended_info.ecx & UINT32_C(0x00200000));

	isa.bmi = !!(structured_feature_info0.ebx & UINT32_C(0x00000008));

	isa.bmi2 = !!(structured_feature_info0.ebx & UINT32_C(0x00000100));

	isa.adx = !!(structured_feature_info0.ebx & UINT32_C(0x00080000));

	isa.aes = !!(basic_info.ecx & UINT32_C(0x02000000));

	isa.vaes = !!(structured_feature_info0.ecx & UINT32_C(0x00000200));

	isa.pclmulqdq = !!(basic_info.ecx & UINT32_C(0x00000002));

	isa.vpclmulqdq = !!(structured_feature_info0.ecx & UINT32_C(0x00000400));

	isa.gfni = !!(structured_feature_info0.ecx & UINT32_C(0x00000100));

	isa.rdrand = !!(basic_info.ecx & UINT32_C(0x40000000));

	isa.rdseed = !!(structured_feature_info0.ebx & UINT32_C(0x00040000));

	isa.sha = !!(structured_feature_info0.ebx & UINT32_C(0x20000000));

	if (vendor == cpuinfo_vendor_via) {
		const struct cpuid_regs padlock_meta_info = cpuid(UINT32_C(0xC0000000));
		const uint32_t max_padlock_index = padlock_meta_info.eax;
		const uint32_t padlock_info_index = UINT32_C(0xC0000001);
		if (max_padlock_index >= padlock_info_index) {
			const struct cpuid_regs padlock_info = cpuid(padlock_info_index);

			const uint32_t padlock_rng_mask = UINT32_C(0x0000000C);
			isa.rng = (padlock_info.edx & padlock_rng_mask) == padlock_rng_mask;

			const uint32_t padlock_ace_mask = UINT32_C(0x000000C0);
			isa.ace = (padlock_info.edx & padlock_ace_mask) == padlock_ace_mask;

			const uint32_t padlock_ace2_mask = UINT32_C(0x00000300);
			isa.ace2 = (padlock_info.edx & padlock_ace2_mask) == padlock_ace2_mask;

			const uint32_t padlock_phe_mask = UINT32_C(0x00000C00);
			isa.phe = (padlock_info.edx & padlock_phe_mask) == padlock_phe_mask;

			const uint32_t padlock_pmm_mask = UINT32_C(0x00003000);
			isa.pmm = (padlock_info.edx & padlock_pmm_mask) == padlock_pmm_mask;
		}
	}

	isa.lwp = !!(extended_info.ecx & UINT32_C(0x00008000));

	isa.rdtscp = !!(extended_info.edx & UINT32_C(0x08000000));

	isa.rdpid = !!(structured_feature_info0.ecx & UINT32_C(0x00400000));

	return isa;
}
