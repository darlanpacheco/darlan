#include <stdint.h>

#include <cpuinfo.h>
#include <x86/api.h>

void cpuinfo_x86_decode_cache_descriptor(
	uint8_t descriptor,
	enum cpuinfo_vendor vendor,
	const struct cpuinfo_x86_model_info* model_info,
	struct cpuinfo_x86_caches* cache,
	struct cpuinfo_tlb* itlb_4KB,
	struct cpuinfo_tlb* itlb_2MB,
	struct cpuinfo_tlb* itlb_4MB,
	struct cpuinfo_tlb* dtlb0_4KB,
	struct cpuinfo_tlb* dtlb0_2MB,
	struct cpuinfo_tlb* dtlb0_4MB,
	struct cpuinfo_tlb* dtlb_4KB,
	struct cpuinfo_tlb* dtlb_2MB,
	struct cpuinfo_tlb* dtlb_4MB,
	struct cpuinfo_tlb* dtlb_1GB,
	struct cpuinfo_tlb* stlb2_4KB,
	struct cpuinfo_tlb* stlb2_2MB,
	struct cpuinfo_tlb* stlb2_1GB,
	uint32_t* prefetch_size) {
	switch (descriptor) {
		case 0x01:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x02:
			*itlb_4MB = (struct cpuinfo_tlb){
				.entries = 2,
				.associativity = 2,
				.pages = CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x03:
			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x04:
			*dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 8,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x05:
			*dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x06:
			cache->l1i = (struct cpuinfo_x86_cache){
				.size = 8 * 1024,
				.associativity = 4,
				.sets = 64,
				.partitions = 1,
				.line_size = 32,
			};
			break;
		case 0x08:
			cache->l1i = (struct cpuinfo_x86_cache){
				.size = 16 * 1024,
				.associativity = 4,
				.sets = 128,
				.partitions = 1,
				.line_size = 32,
			};
			break;
		case 0x09:
			cache->l1i = (struct cpuinfo_x86_cache){
				.size = 32 * 1024,
				.associativity = 4,
				.sets = 128,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x0A:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 8 * 1024,
				.associativity = 2,
				.sets = 128,
				.partitions = 1,
				.line_size = 32,
			};
			break;
		case 0x0B:
			*itlb_4MB = (struct cpuinfo_tlb){
				.entries = 4,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x0C:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 16 * 1024,
				.associativity = 4,
				.sets = 128,
				.partitions = 1,
				.line_size = 32,
			};
			break;
		case 0x0D:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 16 * 1024,
				.associativity = 4,
				.sets = 64,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x0E:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 24 * 1024,
				.associativity = 6,
				.sets = 64,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x1D:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 128 * 1024,
				.associativity = 2,
				.sets = 1024,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x21:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 256 * 1024,
				.associativity = 8,
				.sets = 512,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x22:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 4,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x23:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 8,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x24:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 16,
				.sets = 1024,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x25:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 1024,
				.associativity = 8,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x29:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 4 * 1024 * 1024,
				.associativity = 8,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x2C:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 32 * 1024,
				.associativity = 8,
				.sets = 64,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x30:
			cache->l1i = (struct cpuinfo_x86_cache){
				.size = 32 * 1024,
				.associativity = 8,
				.sets = 64,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x39:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 128 * 1024,
				.associativity = 4,
				.sets = 512,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x3A:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 192 * 1024,
				.associativity = 6,
				.sets = 512,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x3B:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 128 * 1024,
				.associativity = 2,
				.sets = 1024,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x3C:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 256 * 1024,
				.associativity = 4,
				.sets = 1024,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x3D:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 384 * 1024,
				.associativity = 6,
				.sets = 1024,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x3E:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 4,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x40:
			break;
		case 0x41:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 128 * 1024,
				.associativity = 4,
				.sets = 1024,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x42:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 256 * 1024,
				.associativity = 4,
				.sets = 2048,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x43:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 4,
				.sets = 4096,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x44:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 4,
				.sets = 8192,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x45:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 1024,
				.associativity = 4,
				.sets = 16384,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x46:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 4 * 1024 * 1024,
				.associativity = 4,
				.sets = 16384,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x47:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 8 * 1024 * 1024,
				.associativity = 8,
				.sets = 16384,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x48:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 3 * 1024 * 1024,
				.associativity = 12,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x49:
			if ((vendor == cpuinfo_vendor_intel) && (model_info->model == 0x06) &&
			    (model_info->family == 0x0F)) {
				cache->l3 = (struct cpuinfo_x86_cache){
					.size = 4 * 1024 * 1024,
					.associativity = 16,
					.sets = 4096,
					.partitions = 1,
					.line_size = 64,
					.flags = CPUINFO_CACHE_INCLUSIVE,
				};
			} else {
				cache->l2 = (struct cpuinfo_x86_cache){
					.size = 4 * 1024 * 1024,
					.associativity = 16,
					.sets = 4096,
					.partitions = 1,
					.line_size = 64,
					.flags = CPUINFO_CACHE_INCLUSIVE,
				};
			}
			break;
		case 0x4A:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 6 * 1024 * 1024,
				.associativity = 12,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x4B:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 8 * 1024 * 1024,
				.associativity = 16,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x4C:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 12 * 1024 * 1024,
				.associativity = 12,
				.sets = 16384,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x4D:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 16 * 1024 * 1024,
				.associativity = 16,
				.sets = 16384,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x4E:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 6 * 1024 * 1024,
				.associativity = 24,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x4F:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 32,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x50:
			*itlb_4KB = *itlb_2MB = *itlb_4MB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 64,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x51:
			*itlb_4KB = *itlb_2MB = *itlb_4MB = (struct cpuinfo_tlb){
				.entries = 128,
				.associativity = 128,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x52:
			*itlb_4KB = *itlb_2MB = *itlb_4MB = (struct cpuinfo_tlb){
				.entries = 256,
				.associativity = 256,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x55:
			*itlb_2MB = *itlb_4MB = (struct cpuinfo_tlb){
				.entries = 7,
				.associativity = 7,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x56:
			*dtlb0_4MB = (struct cpuinfo_tlb){
				.entries = 16,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x57:
			*dtlb0_4KB = (struct cpuinfo_tlb){
				.entries = 16,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x59:
			*dtlb0_4KB = (struct cpuinfo_tlb){
				.entries = 16,
				.associativity = 16,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x5A:
			*dtlb0_2MB = *dtlb0_4MB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x5B:
			*dtlb_4KB = *dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 64,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x5C:
			*dtlb_4KB = *dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 128,
				.associativity = 128,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x5D:
			*dtlb_4KB = *dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 256,
				.associativity = 256,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x60:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 16 * 1024,
				.associativity = 8,
				.sets = 32,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x61:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 48,
				.associativity = 48,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x63:
			*dtlb_2MB = *dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			*dtlb_1GB = (struct cpuinfo_tlb){
				.entries = 4,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_1GB,
			};
			break;
		case 0x64:
			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 512,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x66:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 8 * 1024,
				.associativity = 4,
				.sets = 32,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x67:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 16 * 1024,
				.associativity = 4,
				.sets = 64,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x68:
			cache->l1d = (struct cpuinfo_x86_cache){
				.size = 32 * 1024,
				.associativity = 4,
				.sets = 128,
				.partitions = 1,
				.line_size = 64,
			};
			break;
		case 0x6A:

			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x6B:
			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 256,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0x6C:
			*dtlb_2MB = *dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 128,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x6D:
			*dtlb_1GB = (struct cpuinfo_tlb){
				.entries = 16,
				.associativity = 16,
				.pages = CPUINFO_PAGE_SIZE_1GB,
			};
			break;
		case 0x70:
			switch (vendor) {
#if CPUINFO_ARCH_X86
				case cpuinfo_vendor_cyrix:
				case cpuinfo_vendor_nsc:
					*dtlb_4KB = *itlb_4KB = (struct cpuinfo_tlb){
						.entries = 32,
						.associativity = 4,
						.pages = CPUINFO_PAGE_SIZE_4KB,
					};
					break;
#endif
				default:
					cache->trace = (struct cpuinfo_trace_cache){
						.uops = 12 * 1024,
						.associativity = 8,
					};
			}
			break;
		case 0x71:
			cache->trace = (struct cpuinfo_trace_cache){
				.uops = 16 * 1024,
				.associativity = 8,
			};
			break;
		case 0x72:
			cache->trace = (struct cpuinfo_trace_cache){
				.uops = 32 * 1024,
				.associativity = 8,
			};
			break;
		case 0x73:
			cache->trace = (struct cpuinfo_trace_cache){
				.uops = 64 * 1024,
				.associativity = 8,
			};
			break;
		case 0x76:
			*itlb_2MB = *itlb_4MB = (struct cpuinfo_tlb){
				.entries = 8,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0x78:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 4,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x79:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 128 * 1024,
				.associativity = 8,
				.sets = 256,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x7A:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 256 * 1024,
				.associativity = 8,
				.sets = 512,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x7B:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 8,
				.sets = 1024,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x7C:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 8,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x7D:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 1024,
				.associativity = 8,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x7F:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 2,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x80:
			switch (vendor) {
#if CPUINFO_ARCH_X86 && !defined(__ANDROID__)
				case cpuinfo_vendor_cyrix:
				case cpuinfo_vendor_nsc:
					cache->l1i = cache->l1d = (struct cpuinfo_x86_cache){
						.size = 16 * 1024,
						.associativity = 4,
						.sets = 256,
						.partitions = 1,
						.line_size = 16,
						.flags = CPUINFO_CACHE_UNIFIED,
					};
					break;
#endif
				default:
					cache->l2 = (struct cpuinfo_x86_cache){
						.size = 512 * 1024,
						.associativity = 8,
						.sets = 1024,
						.partitions = 1,
						.line_size = 64,
						.flags = CPUINFO_CACHE_INCLUSIVE,
					};
			}
			break;
		case 0x82:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 256 * 1024,
				.associativity = 4,
				.sets = 2048,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x83:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 8,
				.sets = 2048,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x84:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 8,
				.sets = 4096,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x85:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 1024,
				.associativity = 8,
				.sets = 8192,
				.partitions = 1,
				.line_size = 32,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x86:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 4,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0x87:
			cache->l2 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 8,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xA0:
			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 32,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xB0:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 128,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xB1:
			*itlb_2MB = (struct cpuinfo_tlb){
				.entries = 8,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			*itlb_4MB = (struct cpuinfo_tlb){
				.entries = 4,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0xB2:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xB3:
			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 128,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xB4:
			*dtlb_4KB = (struct cpuinfo_tlb){
				.entries = 256,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xB5:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xB6:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 128,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xBA:
			*itlb_4KB = (struct cpuinfo_tlb){
				.entries = 64,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xC0:
			*itlb_4KB = *itlb_4MB = (struct cpuinfo_tlb){
				.entries = 8,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0xC1:
			*stlb2_4KB = *stlb2_2MB = (struct cpuinfo_tlb){
				.entries = 1024,
				.associativity = 8,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_2MB,
			};
			break;
		case 0xC2:
			*dtlb_4KB = *dtlb_2MB = (struct cpuinfo_tlb){
				.entries = 16,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_2MB,
			};
			break;
		case 0xC3:
			*stlb2_4KB = *stlb2_2MB = (struct cpuinfo_tlb){
				.entries = 1536,
				.associativity = 6,
				.pages = CPUINFO_PAGE_SIZE_4KB | CPUINFO_PAGE_SIZE_2MB,
			};
			*stlb2_1GB = (struct cpuinfo_tlb){
				.entries = 16,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_1GB,
			};
			break;
		case 0xC4:
			*dtlb_2MB = *dtlb_4MB = (struct cpuinfo_tlb){
				.entries = 32,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_2MB | CPUINFO_PAGE_SIZE_4MB,
			};
			break;
		case 0xCA:
			*stlb2_4KB = (struct cpuinfo_tlb){
				.entries = 512,
				.associativity = 4,
				.pages = CPUINFO_PAGE_SIZE_4KB,
			};
			break;
		case 0xD0:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 512 * 1024,
				.associativity = 4,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xD1:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 4,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xD2:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 2014,
				.associativity = 4,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xD6:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 1024 * 1024,
				.associativity = 8,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xD7:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 1024,
				.associativity = 8,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xD8:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 4 * 1024 * 1024,
				.associativity = 8,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xDC:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 3 * 512 * 1024,
				.associativity = 12,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xDD:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 3 * 1024 * 1024,
				.associativity = 12,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xDE:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 6 * 1024 * 1024,
				.associativity = 12,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xE2:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 2 * 1024 * 1024,
				.associativity = 16,
				.sets = 2048,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xE3:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 4 * 1024 * 1024,
				.associativity = 16,
				.sets = 4096,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xE4:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 8 * 1024 * 1024,
				.associativity = 16,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xEA:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 12 * 1024 * 1024,
				.associativity = 24,
				.sets = 8192,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xEB:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 18 * 1024 * 1024,
				.associativity = 24,
				.sets = 12288,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xEC:
			cache->l3 = (struct cpuinfo_x86_cache){
				.size = 24 * 1024 * 1024,
				.associativity = 24,
				.sets = 16384,
				.partitions = 1,
				.line_size = 64,
				.flags = CPUINFO_CACHE_INCLUSIVE,
			};
			break;
		case 0xF0:
			cache->prefetch_size = 64;
			break;
		case 0xF1:
			cache->prefetch_size = 128;
			break;
	}
}
