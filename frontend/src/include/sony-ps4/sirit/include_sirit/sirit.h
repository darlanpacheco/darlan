
#pragma once

#include <array>
#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <type_traits>
#include <unordered_set>
#include <variant>
#include <vector>

#include <sirit/externals_SPIRV-Headers_include_spirv_unified1/spirv.hpp11>

namespace Sirit {

constexpr std::uint32_t GENERATOR_MAGIC_NUMBER = 0;

class Declarations;
class Operand;
class Stream;

using Literal =
    std::variant<std::uint32_t, std::uint64_t, std::int32_t, std::int64_t, float, double>;

using MemoryAccessLiteral = std::variant<spv::MemoryAccessMask, std::uint32_t>;

struct Id {
    std::uint32_t value;
};

[[nodiscard]] inline bool ValidId(Id id) noexcept {
    return id.value != 0;
}

class Module {
public:
    explicit Module(std::uint32_t version = spv::Version);
    ~Module();

    std::vector<std::uint32_t> Assemble() const;

    void PatchDeferredPhi(const std::function<std::pair<Id, Id>(std::size_t arg, Id parent)>& func);

    void AddExtension(std::string extension_name);

    void AddCapability(spv::Capability capability);

    void SetMemoryModel(spv::AddressingModel addressing_model_, spv::MemoryModel memory_model_);

    void AddEntryPoint(spv::ExecutionModel execution_model, Id entry_point, std::string_view name,
                       std::span<const Id> interfaces = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) void AddEntryPoint(
        spv::ExecutionModel execution_model, Id entry_point, std::string_view name,
                       Ts&&... interfaces) {
        AddEntryPoint(execution_model, std::move(entry_point), name,
                      std::span<const Id>({interfaces...}));
    }

    void AddExecutionMode(Id entry_point, spv::ExecutionMode mode,
                          std::span<const Literal> literals = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Literal>) void AddExecutionMode(
        Id entry_point, spv::ExecutionMode mode, Ts&&... literals) {
        AddExecutionMode(entry_point, mode, std::span<const Literal>({literals...}));
    }

    Id AddLabel(Id label);

    Id AddLabel() {
        return AddLabel(OpLabel());
    }

    Id AddLocalVariable(Id result_type, spv::StorageClass storage_class,
                        std::optional<Id> initializer = std::nullopt);

    Id AddGlobalVariable(Id result_type, spv::StorageClass storage_class,
                         std::optional<Id> initializer = std::nullopt);


    Id TypeVoid();

    Id TypeBool();

    Id TypeInt(int width, bool is_signed);

    Id TypeSInt(int width);

    Id TypeUInt(int width);

    Id TypeFloat(int width);

    Id TypeVector(Id component_type, int component_count);

    Id TypeMatrix(Id column_type, int column_count);

    Id TypeImage(Id sampled_type, spv::Dim dim, int depth, bool arrayed, bool ms, int sampled,
                 spv::ImageFormat image_format,
                 std::optional<spv::AccessQualifier> access_qualifier = std::nullopt);

    Id TypeSampler();

    Id TypeSampledImage(Id image_type);

    Id TypeArray(Id element_type, Id length);

    Id TypeRuntimeArray(Id element_type);

    Id TypeStruct(std::span<const Id> members = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id TypeStruct(Ts&&... members) {
        return TypeStruct(std::span<const Id>({members...}));
    }

    Id TypeOpaque(std::string_view name);

    Id TypePointer(spv::StorageClass storage_class, Id type);

    Id TypeFunction(Id return_type, std::span<const Id> arguments = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        TypeFunction(Id return_type, Ts&&... arguments) {
        return TypeFunction(return_type, std::span<const Id>({arguments...}));
    }

    Id TypeEvent();

    Id TypeDeviceEvent();

    Id TypeReserveId();

    Id TypeQueue();

    Id TypePipe(spv::AccessQualifier access_qualifier);


    Id ConstantTrue(Id result_type);

    Id ConstantFalse(Id result_type);

    Id Constant(Id result_type, const Literal& literal);

    Id ConstantComposite(Id result_type, std::span<const Id> constituents);

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        ConstantComposite(Id result_type, Ts&&... constituents) {
        return ConstantComposite(result_type, std::span<const Id>({constituents...}));
    }

    Id ConstantSampler(Id result_type, spv::SamplerAddressingMode addressing_mode, bool normalized,
                       spv::SamplerFilterMode filter_mode);

    Id ConstantNull(Id result_type);


    Id OpFunction(Id result_type, spv::FunctionControlMask function_control, Id function_type);

    void OpFunctionEnd();

    Id OpFunctionCall(Id result_type, Id function, std::span<const Id> arguments = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpFunctionCall(Id result_type, Id function, Ts&&... arguments) {
        return OpFunctionCall(result_type, function, std::span<const Id>({arguments...}));
    }

    Id OpFunctionParameter(Id result_type);


    Id OpPhi(Id result_type, std::span<const Id> operands);

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpPhi(Id result_type, Ts&&... operands) {
        return OpPhi(result_type, std::span<const Id>({operands...}));
    }

    Id DeferredOpPhi(Id result_type, std::span<const Id> blocks);

    Id OpLoopMerge(Id merge_block, Id continue_target, spv::LoopControlMask loop_control,
                   std::span<const Id> literals = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpLoopMerge(Id merge_block, Id continue_target, spv::LoopControlMask loop_control,
                   Ts&&... literals) {
        return OpLoopMerge(merge_block, continue_target, loop_control,
                           std::span<const Id>({literals...}));
    }

    Id OpSelectionMerge(Id merge_block, spv::SelectionControlMask selection_control);

    Id OpLabel();

    Id OpLabel(std::string_view label_name) {
        return Name(OpLabel(), label_name);
    }

    Id OpBranch(Id target_label);

    Id OpBranchConditional(Id condition, Id true_label, Id false_label,
                           std::uint32_t true_weight = 0, std::uint32_t false_weight = 0);

    Id OpSwitch(Id selector, Id default_label, std::span<const Literal> literals,
                std::span<const Id> labels);

    void OpReturn();

    void OpUnreachable();

    Id OpReturnValue(Id value);

    void OpKill();

    void OpDemoteToHelperInvocationEXT();


    Id Name(Id target, std::string_view name);

    Id MemberName(Id type, std::uint32_t member, std::string_view name);

    Id String(std::string_view string);

    Id OpLine(Id file, Literal line, Literal column);


    Id OpImageTexelPointer(Id result_type, Id image, Id coordinate, Id sample);

    Id OpLoad(Id result_type, Id pointer,
        std::span<const MemoryAccessLiteral> memory_access = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, MemoryAccessLiteral>) Id
        OpLoad(Id result_type, Id pointer, Ts&&... memory_access) {
        return OpLoad(result_type, pointer, std::span<const MemoryAccessLiteral>({memory_access...}));
    }

    Id OpStore(Id pointer, Id object,
               std::span<const MemoryAccessLiteral> memory_access = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, MemoryAccessLiteral>) Id
        OpStore(Id pointer, Id object, Ts&&... memory_access) {
        return OpStore(pointer, object, std::span<const MemoryAccessLiteral>({memory_access...}));
    }

    Id OpAccessChain(Id result_type, Id base, std::span<const Id> indexes = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpAccessChain(Id result_type, Id base, Ts&&... indexes) {
        return OpAccessChain(result_type, base, std::span<const Id>({indexes...}));
    }

    Id OpVectorExtractDynamic(Id result_type, Id vector, Id index);

    Id OpVectorInsertDynamic(Id result_type, Id vector, Id component, Id index);

    Id OpVectorShuffle(Id result_type, Id vector_1, Id vector_2, std::span<const Literal> components);

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Literal>) Id
        OpVectorShuffle(Id result_type, Id vector_1, Id vector_2, Ts&&... components) {
        const Literal stack_literals[] = {std::forward<Ts>(components)...};
        return OpVectorShuffle(result_type, vector_1, vector_2, std::span<const Literal>{stack_literals});
    }

    Id OpCompositeInsert(Id result_type, Id object, Id composite,
                         std::span<const Literal> indexes = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Literal>) Id
        OpCompositeInsert(Id result_type, Id object, Id composite, Ts&&... indexes) {
        const Literal stack_indexes[] = {std::forward<Ts>(indexes)...};
        return OpCompositeInsert(result_type, object, composite,
                                 std::span<const Literal>{stack_indexes});
    }

    Id OpCompositeExtract(Id result_type, Id composite, std::span<const Literal> indexes = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Literal>) Id
        OpCompositeExtract(Id result_type, Id composite, Ts&&... indexes) {
        const Literal stack_indexes[] = {std::forward<Ts>(indexes)...};
        return OpCompositeExtract(result_type, composite, std::span<const Literal>{stack_indexes});
    }

    Id OpCompositeConstruct(Id result_type, std::span<const Id> ids);

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpCompositeConstruct(Id result_type, Ts&&... ids) {
        return OpCompositeConstruct(result_type, std::span<const Id>({ids...}));
    }


    Id Decorate(Id target, spv::Decoration decoration, std::span<const Literal> literals = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Literal>) Id
        Decorate(Id target, spv::Decoration decoration, Ts&&... literals) {
        const Literal stack_literals[] = {std::forward<Ts>(literals)...};
        return Decorate(target, decoration, std::span<const Literal>{stack_literals});
    }

    template <typename T>
    requires std::is_enum_v<T> Id Decorate(Id target, spv::Decoration decoration, T literal) {
        return Decorate(target, decoration, static_cast<std::uint32_t>(literal));
    }

    Id MemberDecorate(Id structure_type, Literal member, spv::Decoration decoration,
                      std::span<const Literal> literals = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Literal>) Id
        MemberDecorate(Id structure_type, Literal member, spv::Decoration decoration,
                      Ts&&... literals) {
        const Literal stack_literals[] = {std::forward<Ts>(literals)...};
        return MemberDecorate(structure_type, member, decoration,
                              std::span<const Literal>{stack_literals});
    }


    Id OpUndef(Id result_type);

    void OpEmitVertex();

    void OpEndPrimitive();

    void OpEmitStreamVertex(Id stream);

    void OpEndStreamPrimitive(Id stream);

    Id OpReadClockKHR(Id result_type, Id scope);


    Id OpControlBarrier(Id execution, Id memory, Id semantics);

    Id OpMemoryBarrier(Id scope, Id semantics);


    Id OpAny(Id result_type, Id vector);

    Id OpAll(Id result_type, Id vector);

    Id OpIsNan(Id result_type, Id operand);

    Id OpIsInf(Id result_type, Id operand);

    Id OpLogicalEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpLogicalNotEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpLogicalOr(Id result_type, Id operand_1, Id operand_2);

    Id OpLogicalAnd(Id result_type, Id operand_1, Id operand_2);

    Id OpLogicalNot(Id result_type, Id operand);

    Id OpSelect(Id result_type, Id condition, Id operand_1, Id operand_2);

    Id OpIEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpINotEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpUGreaterThan(Id result_type, Id operand_1, Id operand_2);

    Id OpSGreaterThan(Id result_type, Id operand_1, Id operand_2);

    Id OpUGreaterThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpSGreaterThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpULessThan(Id result_type, Id operand_1, Id operand_2);

    Id OpSLessThan(Id result_type, Id operand_1, Id operand_2);

    Id OpULessThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpSLessThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFOrdEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFUnordEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFOrdNotEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFUnordNotEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFOrdLessThan(Id result_type, Id operand_1, Id operand_2);

    Id OpFUnordLessThan(Id result_type, Id operand_1, Id operand_2);

    Id OpFOrdGreaterThan(Id result_type, Id operand_1, Id operand_2);

    Id OpFUnordGreaterThan(Id result_type, Id operand_1, Id operand_2);

    Id OpFOrdLessThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFUnordLessThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFOrdGreaterThanEqual(Id result_type, Id operand_1, Id operand_2);

    Id OpFUnordGreaterThanEqual(Id result_type, Id operand_1, Id operand_2);


    Id OpConvertFToU(Id result_type, Id operand);

    Id OpConvertFToS(Id result_type, Id operand);

    Id OpConvertSToF(Id result_type, Id operand);

    Id OpConvertUToF(Id result_type, Id operand);

    Id OpConvertUToPtr(Id result_type, Id operand);

    Id OpConvertPtrToU(Id result_type, Id operand);

    Id OpUConvert(Id result_type, Id operand);

    Id OpSConvert(Id result_type, Id operand);

    Id OpFConvert(Id result_type, Id operand);

    Id OpQuantizeToF16(Id result_type, Id operand);

    Id OpBitcast(Id result_type, Id operand);


    Id OpShiftRightLogical(Id result_type, Id base, Id shift);

    Id OpShiftRightArithmetic(Id result_type, Id base, Id shift);

    Id OpShiftLeftLogical(Id result_type, Id base, Id shift);

    Id OpBitwiseOr(Id result_type, Id operand_1, Id operand_2);

    Id OpBitwiseXor(Id result_type, Id operand_1, Id operand_2);

    Id OpBitwiseAnd(Id result_type, Id operand_1, Id operand_2);

    Id OpNot(Id result_type, Id operand);

    Id OpBitFieldInsert(Id result_type, Id base, Id insert, Id offset, Id count);

    Id OpBitFieldSExtract(Id result_type, Id base, Id offset, Id count);

    Id OpBitFieldUExtract(Id result_type, Id base, Id offset, Id count);

    Id OpBitReverse(Id result_type, Id base);

    Id OpBitCount(Id result_type, Id base);


    Id OpSNegate(Id result_type, Id operand);

    Id OpFNegate(Id result_type, Id operand);

    Id OpIAdd(Id result_type, Id operand_1, Id operand_2);

    Id OpFAdd(Id result_type, Id operand_1, Id operand_2);

    Id OpISub(Id result_type, Id operand_1, Id operand_2);

    Id OpFSub(Id result_type, Id operand_1, Id operand_2);

    Id OpIMul(Id result_type, Id operand_1, Id operand_2);

    Id OpFMul(Id result_type, Id operand_1, Id operand_2);

    Id OpSMulExtended(Id result_type, Id operand_1, Id operand_2);

    Id OpUMulExtended(Id result_type, Id operand_1, Id operand_2);

    Id OpUDiv(Id result_type, Id operand_1, Id operand_2);

    Id OpSDiv(Id result_type, Id operand_1, Id operand_2);

    Id OpFDiv(Id result_type, Id operand_1, Id operand_2);

    Id OpUMod(Id result_type, Id operand_1, Id operand_2);

    Id OpSMod(Id result_type, Id operand_1, Id operand_2);

    Id OpFMod(Id result_type, Id operand_1, Id operand_2);

    Id OpSRem(Id result_type, Id operand_1, Id operand_2);

    Id OpFRem(Id result_type, Id operand_1, Id operand_2);

    Id OpIAddCarry(Id result_type, Id operand_1, Id operand_2);

    Id OpVectorTimesScalar(Id result_type, Id operand_1, Id operand_2);

    Id OpDot(Id result_type, Id operand_1, Id operand_2);


    Id OpExtInst(Id result_type, Id set, std::uint32_t instruction, std::span<const Id> operands);

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpExtInst(Id result_type, Id set, std::uint32_t instruction, Ts&&... operands) {
        return OpExtInst(result_type, set, instruction, std::span<const Id>({operands...}));
    }

    Id OpFAbs(Id result_type, Id x);

    Id OpSAbs(Id result_type, Id x);

    Id OpRound(Id result_type, Id x);

    Id OpRoundEven(Id result_type, Id x);

    Id OpTrunc(Id result_type, Id x);

    Id OpFSign(Id result_type, Id x);

    Id OpSSign(Id result_type, Id x);

    Id OpFloor(Id result_type, Id x);

    Id OpCeil(Id result_type, Id x);

    Id OpFract(Id result_type, Id x);

    Id OpSin(Id result_type, Id x);

    Id OpCos(Id result_type, Id x);

    Id OpAsin(Id result_type, Id x);

    Id OpAcos(Id result_type, Id x);

    Id OpPow(Id result_type, Id x, Id y);

    Id OpExp(Id result_type, Id x);

    Id OpLog(Id result_type, Id x);

    Id OpExp2(Id result_type, Id x);

    Id OpLog2(Id result_type, Id x);

    Id OpSqrt(Id result_type, Id x);

    Id OpInverseSqrt(Id result_type, Id x);

    Id OpLdexp(Id result_type, Id x, Id exp);

    Id OpFMin(Id result_type, Id x, Id y);

    Id OpUMin(Id result_type, Id x, Id y);

    Id OpSMin(Id result_type, Id x, Id y);

    Id OpNMin(Id result_type, Id x, Id y);

    Id OpFMax(Id result_type, Id x, Id y);

    Id OpUMax(Id result_type, Id x, Id y);

    Id OpSMax(Id result_type, Id x, Id y);

    Id OpNMax(Id result_type, Id x, Id y);

    Id OpFClamp(Id result_type, Id x, Id min_val, Id max_val);

    Id OpNClamp(Id result_type, Id x, Id min_val, Id max_val);

    Id OpUClamp(Id result_type, Id x, Id min_val, Id max_val);

    Id OpSClamp(Id result_type, Id x, Id min_val, Id max_val);

    Id OpFma(Id result_type, Id a, Id b, Id c);

    Id OpFrexpStruct(Id result_type, Id x);

    Id OpPackHalf2x16(Id result_type, Id v);

    Id OpUnpackHalf2x16(Id result_type, Id v);

    Id OpPackUnorm2x16(Id result_type, Id v);

    Id OpUnpackUnorm2x16(Id result_type, Id v);

    Id OpPackSnorm2x16(Id result_type, Id v);

    Id OpUnpackSnorm2x16(Id result_type, Id v);

    Id OpPackUnorm4x8(Id result_type, Id v);

    Id OpUnpackUnorm4x8(Id result_type, Id v);

    Id OpPackSnorm4x8(Id result_type, Id v);

    Id OpUnpackSnorm4x8(Id result_type, Id v);

    Id OpFindILsb(Id result_type, Id value);

    Id OpFindSMsb(Id result_type, Id value);

    Id OpFindUMsb(Id result_type, Id value);

    Id OpInterpolateAtCentroid(Id result_type, Id interpolant);

    Id OpInterpolateAtSample(Id result_type, Id interpolant, Id sample);

    Id OpInterpolateAtOffset(Id result_type, Id interpolant, Id offset);

    Id OpNormalize(Id result_type, Id x);

    Id OpCross(Id result_type, Id x, Id y);

    Id OpLength(Id result_type, Id x);

    Id OpFMix(Id result_type, Id x, Id y, Id a);


    Id OpDPdx(Id result_type, Id operand);

    Id OpDPdy(Id result_type, Id operand);

    Id OpFwidth(Id result_type, Id operand);

    Id OpDPdxFine(Id result_type, Id operand);

    Id OpDPdyFine(Id result_type, Id operand);

    Id OpFwidthFine(Id result_type, Id operand);

    Id OpDPdxCoarse(Id result_type, Id operand);

    Id OpDPdyCoarse(Id result_type, Id operand);

    Id OpFwidthCoarse(Id result_type, Id operand);


    Id OpSampledImage(Id result_type, Id image, Id sampler);

    Id OpImageSampleImplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
                                std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleImplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleImplicitLod(result_type, sampled_image, coordinate, image_operands,
                                        std::span<const Id>({operands...}));
    }

    Id OpImageSampleExplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                spv::ImageOperandsMask image_operands,
                                std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleExplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleExplicitLod(result_type, sampled_image, coordinate, image_operands,
                                        std::span<const Id>({operands...}));
    }

    Id OpImageSampleDrefImplicitLod(
        Id result_type, Id sampled_image, Id coordinate, Id dref,
        std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
        std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleDrefImplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                    spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleDrefImplicitLod(result_type, sampled_image, coordinate, dref,
                                            image_operands, std::span<const Id>({operands...}));
    }

    Id OpImageSampleDrefExplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                    spv::ImageOperandsMask image_operands,
                                    std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleDrefExplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                    spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleDrefExplicitLod(result_type, sampled_image, coordinate, dref,
                                            image_operands, std::span<const Id>({operands...}));
    }

    Id OpImageSampleProjImplicitLod(
        Id result_type, Id sampled_image, Id coordinate,
        std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
        std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleProjImplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                    spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleProjImplicitLod(result_type, sampled_image, coordinate, image_operands,
                                            std::span<const Id>({operands...}));
    }

    Id OpImageSampleProjExplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                    spv::ImageOperandsMask image_operands,
                                    std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleProjExplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                    spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleProjExplicitLod(result_type, sampled_image, coordinate, image_operands,
                                            std::span<const Id>({operands...}));
    }

    Id OpImageSampleProjDrefImplicitLod(
        Id result_type, Id sampled_image, Id coordinate, Id dref,
        std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
        std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleProjDrefImplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                        spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleProjDrefImplicitLod(result_type, sampled_image, coordinate, dref,
                                                image_operands, std::span<const Id>({operands...}));
    }

    Id OpImageSampleProjDrefExplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                        spv::ImageOperandsMask image_operands,
                                        std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageSampleProjDrefExplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                        spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageSampleProjDrefExplicitLod(result_type, sampled_image, coordinate, dref,
                                                image_operands, std::span<const Id>({operands...}));
    }

    Id OpImageFetch(Id result_type, Id sampled_image, Id coordinate,
                    std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
                    std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageFetch(Id result_type, Id sampled_image, Id coordinate,
                    spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageFetch(result_type, sampled_image, coordinate, image_operands,
                            std::span<const Id>({operands...}));
    }

    Id OpImageGather(Id result_type, Id sampled_image, Id coordinate, Id component,
                     std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
                     std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageGather(Id result_type, Id sampled_image, Id coordinate, Id component,
                     spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageGather(result_type, sampled_image, coordinate, component, image_operands,
                             std::span<const Id>({operands...}));
    }

    Id OpImageDrefGather(Id result_type, Id sampled_image, Id coordinate, Id dref,
                         std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
                         std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageDrefGather(Id result_type, Id sampled_image, Id coordinate, Id dref,
                         spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageDrefGather(result_type, sampled_image, coordinate, dref, image_operands,
                                 std::span<const Id>({operands...}));
    }

    Id OpImageRead(Id result_type, Id sampled_image, Id coordinate,
                   std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
                   std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageRead(Id result_type, Id sampled_image, Id coordinate,
                   spv::ImageOperandsMask image_operands, Ts&&... operands) {
        return OpImageRead(result_type, sampled_image, coordinate, image_operands,
                           std::span<const Id>({operands...}));
    }

    Id OpImageWrite(Id image, Id coordinate, Id texel,
                    std::optional<spv::ImageOperandsMask> image_operands = std::nullopt,
                    std::span<const Id> operands = {});

    template <typename... Ts>
    requires(...&& std::is_convertible_v<Ts, Id>) Id
        OpImageWrite(Id image, Id coordinate, Id texel, spv::ImageOperandsMask image_operands,
                    Ts&&... operands) {
        return OpImageWrite(image, coordinate, texel, image_operands,
                            std::span<const Id>({operands...}));
    }

    Id OpImage(Id result_type, Id sampled_image);

    Id OpImageQuerySizeLod(Id result_type, Id image, Id level_of_detail);

    Id OpImageQuerySize(Id result_type, Id image);

    Id OpImageQueryLod(Id result_type, Id image, Id coordinate);

    Id OpImageQueryLevels(Id result_type, Id image);

    Id OpImageQuerySamples(Id result_type, Id image);

    Id OpImageSparseSampleImplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                      std::optional<spv::ImageOperandsMask> image_operands,
                                      std::span<const Id> operands);

    Id OpImageSparseSampleExplicitLod(Id result_type, Id sampled_image, Id coordinate,
                                      spv::ImageOperandsMask image_operands,
                                      std::span<const Id> operands);

    Id OpImageSparseSampleDrefImplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                          std::optional<spv::ImageOperandsMask> image_operands,
                                          std::span<const Id> operands);

    Id OpImageSparseSampleDrefExplicitLod(Id result_type, Id sampled_image, Id coordinate, Id dref,
                                          spv::ImageOperandsMask image_operands,
                                          std::span<const Id> operands);

    Id OpImageSparseFetch(Id result_type, Id image, Id coordinate,
                          std::optional<spv::ImageOperandsMask> image_operands,
                          std::span<const Id> operands);

    Id OpImageSparseGather(Id result_type, Id sampled_image, Id coordinate, Id component,
                           std::optional<spv::ImageOperandsMask> image_operands,
                           std::span<const Id> operands);

    Id OpImageSparseDrefGather(Id result_type, Id sampled_image, Id coordinate, Id dref,
                               std::optional<spv::ImageOperandsMask> image_operands,
                               std::span<const Id> operands);

    Id OpImageSparseTexelsResident(Id result_type, Id resident_code);

    Id OpImageSparseRead(Id result_type, Id image, Id coordinate,
                         std::optional<spv::ImageOperandsMask> image_operands,
                         std::span<const Id> operands);


    Id OpSubgroupBallotKHR(Id result_type, Id predicate);

    Id OpSubgroupReadInvocationKHR(Id result_type, Id value, Id index);

    Id OpSubgroupAllKHR(Id result_type, Id predicate);

    Id OpSubgroupAnyKHR(Id result_type, Id predicate);

    Id OpSubgroupAllEqualKHR(Id result_type, Id predicate);

    Id OpGroupNonUniformBallotFindLSB(Id result_type, Id scope, Id value);

    Id OpGroupNonUniformIAdd(Id result_type, Id scope, spv::GroupOperation group_operation, Id value);

    Id OpGroupNonUniformBroadcast(Id result_type, Id scope, Id value, Id id);

    Id OpGroupNonUniformBroadcastFirst(Id result_type, Id scope, Id value);

    Id OpGroupNonUniformShuffle(Id result_type, Id scope, Id value, Id invocation_id);

    Id OpGroupNonUniformShuffleXor(Id result_type, Id scope, Id value, Id mask);

    Id OpGroupNonUniformElect(Id result_type, Id scope);

    Id OpGroupNonUniformAll(Id result_type, Id scope, Id predicate);

    Id OpGroupNonUniformAny(Id result_type, Id scope, Id predicate);

    Id OpGroupNonUniformAllEqual(Id result_type, Id scope, Id value);

    Id OpGroupNonUniformBallot(Id result_type, Id scope, Id predicate);

    Id OpGroupNonUniformInverseBallot(Id result_type, Id scope, Id value);

    Id OpGroupNonUniformBallotBitCount(Id result_type, Id scope, spv::GroupOperation group_op, Id value);

    Id OpGroupNonUniformQuadBroadcast(Id result_type, Id scope, Id value, Id index);


    Id OpAtomicLoad(Id result_type, Id pointer, Id memory, Id semantics);

    Id OpAtomicStore(Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicExchange(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicCompareExchange(Id result_type, Id pointer, Id memory, Id equal, Id unequal,
                               Id value, Id comparator);

    Id OpAtomicIIncrement(Id result_type, Id pointer, Id memory, Id semantics);

    Id OpAtomicIDecrement(Id result_type, Id pointer, Id memory, Id semantics);

    Id OpAtomicIAdd(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicISub(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicSMin(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicUMin(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicSMax(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicUMax(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicFMax(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicFMin(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicAnd(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicOr(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpAtomicXor(Id result_type, Id pointer, Id memory, Id semantics, Id value);

    Id OpDebugPrintf(Id fmt, std::span<const Id> fmt_args);

    Id OpCubeFaceCoordAMD(Id result_type, Id cube_coords);

    Id OpCubeFaceIndexAMD(Id result_type, Id cube_coords);

    Id OpTimeAMD(Id result_type);

    Id OpFMin3AMD(Id result_type, Id x, Id y, Id z);

    Id OpUMin3AMD(Id result_type, Id x, Id y, Id z);

    Id OpSMin3AMD(Id result_type, Id x, Id y, Id z);

    Id OpFMax3AMD(Id result_type, Id x, Id y, Id z);

    Id OpUMax3AMD(Id result_type, Id x, Id y, Id z);

    Id OpSMax3AMD(Id result_type, Id x, Id y, Id z);

    Id OpFMid3AMD(Id result_type, Id x, Id y, Id z);

    Id OpUMid3AMD(Id result_type, Id x, Id y, Id z);

    Id OpSMid3AMD(Id result_type, Id x, Id y, Id z);

    Id OpInterpolateAtVertexAMD(Id result_type, Id interpolant, Id vertex_index);

private:
    Id GetGLSLstd450();
    Id GetNonSemanticDebugPrintf();
    Id GetAmdGcnShader();
    Id GetAmdShaderTrinaryMinMax();
    Id GetAmdExplicitVertexParameter();

    std::uint32_t version{};
    std::uint32_t bound{};

    std::unordered_set<std::string> extensions;
    std::unordered_set<spv::Capability> capabilities;
    std::optional<Id> glsl_std_450;
    std::optional<Id> non_semantic_debug_printf;
    std::optional<Id> amd_gcn_shader;
    std::optional<Id> amd_shader_trinary_minmax;
    std::optional<Id> amd_explicit_vertex_parameter;

    spv::AddressingModel addressing_model{spv::AddressingModel::Logical};
    spv::MemoryModel memory_model{spv::MemoryModel::GLSL450};

    std::unique_ptr<Stream> ext_inst_imports;
    std::unique_ptr<Stream> entry_points;
    std::unique_ptr<Stream> execution_modes;
    std::unique_ptr<Stream> debug;
    std::unique_ptr<Stream> debug_name;
    std::unique_ptr<Stream> annotations;
    std::unique_ptr<Declarations> declarations;
    std::unique_ptr<Stream> global_variables;
    std::unique_ptr<Stream> code;
    std::vector<std::uint32_t> deferred_phi_nodes;
};

}
