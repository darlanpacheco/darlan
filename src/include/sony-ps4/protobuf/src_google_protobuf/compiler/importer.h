

#ifndef GOOGLE_PROTOBUF_COMPILER_IMPORTER_H__
#define GOOGLE_PROTOBUF_COMPILER_IMPORTER_H__

#include <string>
#include <utility>
#include <vector>

#include "abseil-cpp_absl/strings/string_view.h"
#include "protobuf/src_google_protobuf/compiler/parser.h"
#include "protobuf/src_google_protobuf/descriptor.h"
#include "protobuf/src_google_protobuf/descriptor_database.h"

#include "protobuf/src_google_protobuf/port_def.inc"

namespace google {
namespace protobuf {

namespace io {
class ZeroCopyInputStream;
}

namespace compiler {

class Importer;
class MultiFileErrorCollector;
class SourceTree;
class DiskSourceTree;


class PROTOBUF_EXPORT SourceTreeDescriptorDatabase : public DescriptorDatabase {
 public:
  SourceTreeDescriptorDatabase(SourceTree* source_tree);

  SourceTreeDescriptorDatabase(SourceTree* source_tree,
                               DescriptorDatabase* fallback_database);
  ~SourceTreeDescriptorDatabase() override;

  void RecordErrorsTo(MultiFileErrorCollector* error_collector) {
    error_collector_ = error_collector;
  }

  DescriptorPool::ErrorCollector* GetValidationErrorCollector() {
    using_validation_error_collector_ = true;
    return &validation_error_collector_;
  }

  void AddExtensionDeclarationsFile(absl::string_view proto_file_name,
                                    absl::string_view message_name,
                                    absl::string_view declarations_file_name) {
    declarations_files_[proto_file_name].emplace_back(message_name,
                                                      declarations_file_name);
  }

  bool FindFileByName(absl::string_view filename,
                      FileDescriptorProto* output) override;
  bool FindFileContainingSymbol(absl::string_view symbol_name,
                                FileDescriptorProto* output) override;
  bool FindFileContainingExtension(absl::string_view containing_type,
                                   int field_number,
                                   FileDescriptorProto* output) override;

 private:
  bool ReadExtensionDeclarations(absl::string_view filename,
                                 FileDescriptorProto* output) const;

  class SingleFileErrorCollector;

  SourceTree* source_tree_;
  DescriptorDatabase* fallback_database_;
  MultiFileErrorCollector* error_collector_;

  class PROTOBUF_EXPORT ValidationErrorCollector
      : public DescriptorPool::ErrorCollector {
   public:
    ValidationErrorCollector(SourceTreeDescriptorDatabase* owner);
    ~ValidationErrorCollector() override;

    void RecordError(absl::string_view filename, absl::string_view element_name,
                     const Message* descriptor, ErrorLocation location,
                     absl::string_view message) override;

    void RecordWarning(absl::string_view filename,
                       absl::string_view element_name,
                       const Message* descriptor, ErrorLocation location,
                       absl::string_view message) override;

   private:
    SourceTreeDescriptorDatabase* owner_;
  };
  friend class ValidationErrorCollector;

  bool using_validation_error_collector_;
  SourceLocationTable source_locations_;
  ValidationErrorCollector validation_error_collector_;
  absl::flat_hash_map<std::string,
                      std::vector<std::pair<std::string, std::string>>>
      declarations_files_;
};

class PROTOBUF_EXPORT Importer {
 public:
  Importer(SourceTree* source_tree, MultiFileErrorCollector* error_collector);
  Importer(const Importer&) = delete;
  Importer& operator=(const Importer&) = delete;
  ~Importer();

  const FileDescriptor* Import(const std::string& filename);

  inline const DescriptorPool* pool() const { return &pool_; }

  void AddDirectInputFile(absl::string_view file_name,
                          bool unused_import_is_error = false);
  void ClearDirectInputFiles();


 private:
  SourceTreeDescriptorDatabase database_;
  DescriptorPool pool_;
};

class PROTOBUF_EXPORT MultiFileErrorCollector {
 public:
  MultiFileErrorCollector() = default;
  MultiFileErrorCollector(const MultiFileErrorCollector&) = delete;
  MultiFileErrorCollector& operator=(const MultiFileErrorCollector&) = delete;
  virtual ~MultiFileErrorCollector();

  virtual void RecordError(absl::string_view filename, int line, int column,
                           absl::string_view message)
      = 0;
  virtual void RecordWarning(absl::string_view filename, int line, int column,
                             absl::string_view message) {
  }

};

class PROTOBUF_EXPORT SourceTree {
 public:
  SourceTree() = default;
  SourceTree(const SourceTree&) = delete;
  SourceTree& operator=(const SourceTree&) = delete;
  virtual ~SourceTree();

  virtual io::ZeroCopyInputStream* Open(absl::string_view filename) = 0;

  virtual std::string GetLastErrorMessage();
};

class PROTOBUF_EXPORT DiskSourceTree : public SourceTree {
 public:
  DiskSourceTree();
  DiskSourceTree(const DiskSourceTree&) = delete;
  DiskSourceTree& operator=(const DiskSourceTree&) = delete;
  ~DiskSourceTree() override;

  void MapPath(absl::string_view virtual_path, absl::string_view disk_path);

  enum DiskFileToVirtualFileResult {
    SUCCESS,
    SHADOWED,
    CANNOT_OPEN,
    NO_MAPPING
  };

  DiskFileToVirtualFileResult DiskFileToVirtualFile(
      absl::string_view disk_file, std::string* virtual_file,
      std::string* shadowing_disk_file);

  bool VirtualFileToDiskFile(absl::string_view virtual_file,
                             std::string* disk_file);

  io::ZeroCopyInputStream* Open(absl::string_view filename) override;

  std::string GetLastErrorMessage() override;

 private:
  struct Mapping {
    std::string virtual_path;
    std::string disk_path;

    inline Mapping(std::string virtual_path_param, std::string disk_path_param)
        : virtual_path(std::move(virtual_path_param)),
          disk_path(std::move(disk_path_param)) {}
  };
  std::vector<Mapping> mappings_;
  std::string last_error_message_;

  io::ZeroCopyInputStream* OpenVirtualFile(absl::string_view virtual_file,
                                           std::string* disk_file);

  io::ZeroCopyInputStream* OpenDiskFile(absl::string_view filename);
};

}
}
}

#include "protobuf/src_google_protobuf/port_undef.inc"

#endif
