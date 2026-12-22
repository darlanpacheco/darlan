#pragma once

#if defined(__clang__)
#pragma clang diagnostic ignored "-Wunknown-pragmas"
#elif defined(__GNUC__)
#pragma GCC diagnostic ignored "-Wunknown-pragmas"
#endif

#ifdef _MSC_VER
#pragma warning(disable : 4251)
#endif

#pragma region IGFD LICENSE


#pragma endregion

#pragma region IGFD DOCUMENTATION


#pragma endregion

#pragma region IGFD VERSION

#define IMGUIFILEDIALOG_VERSION "v0.6.6.1"

#pragma endregion

#pragma region CONFIG FILE INCLUSION

#ifndef CUSTOM_IMGUIFILEDIALOG_CONFIG
#include "ImGuiFileDialogConfig.h"
#else
#include CUSTOM_IMGUIFILEDIALOG_CONFIG
#endif

#pragma endregion

#pragma region FLAGS : FileStyleFlags

typedef int IGFD_FileStyleFlags;
enum IGFD_FileStyleFlags_
{
    IGFD_FileStyle_None = 0,
    IGFD_FileStyleByTypeFile = (1 << 0),
    IGFD_FileStyleByTypeDir = (1 << 1),
    IGFD_FileStyleByTypeLink = (1 << 2),
    IGFD_FileStyleByExtention = (1 << 3),
    IGFD_FileStyleByFullName = (1 << 4),
    IGFD_FileStyleByContainedInFullName = (1 << 5),
};

#pragma endregion

#pragma region FLAGS : ImGuiFileDialogFlags

typedef int ImGuiFileDialogFlags;
enum ImGuiFileDialogFlags_ {
    ImGuiFileDialogFlags_None = 0,
    ImGuiFileDialogFlags_ConfirmOverwrite = (1 << 0),
    ImGuiFileDialogFlags_DontShowHiddenFiles = (1 << 1),
    ImGuiFileDialogFlags_DisableCreateDirectoryButton = (1 << 2),
    ImGuiFileDialogFlags_HideColumnType = (1 << 3),
    ImGuiFileDialogFlags_HideColumnSize = (1 << 4),
    ImGuiFileDialogFlags_HideColumnDate = (1 << 5),
    ImGuiFileDialogFlags_NoDialog = (1 << 6),
    ImGuiFileDialogFlags_ReadOnlyFileNameField = (1 << 7),
    ImGuiFileDialogFlags_CaseInsensitiveExtention = (1 << 8),
    ImGuiFileDialogFlags_Modal = (1 << 9),
    ImGuiFileDialogFlags_DisableThumbnailMode = (1 << 10),
    ImGuiFileDialogFlags_DisableBookmarkMode = (1 << 11),
    ImGuiFileDialogFlags_DisableQuickPathSelection = (1 << 12),

    ImGuiFileDialogFlags_Default = ImGuiFileDialogFlags_ConfirmOverwrite |
                                   ImGuiFileDialogFlags_Modal |
                                   ImGuiFileDialogFlags_HideColumnType
};

typedef int IGFD_ResultMode;
enum IGFD_ResultMode_ {
    IGFD_ResultMode_AddIfNoFileExt = 0,

    IGFD_ResultMode_OverwriteFileExt = 1,

    IGFD_ResultMode_KeepInputFile = 2
};

#pragma endregion

#pragma region Common Cpp& C Structures

#ifdef USE_THUMBNAILS
struct IGFD_Thumbnail_Info {
    int isReadyToDisplay = 0;
    int isReadyToUpload = 0;
    int isLoadingOrLoaded = 0;
    int textureWidth = 0;
    int textureHeight = 0;
    int textureChannels = 0;
    unsigned char* textureFileDatas = 0;
    void* textureID = 0;
    void* userDatas = 0;
};
#endif

#pragma endregion

#ifdef __cplusplus

#pragma region Includes

#ifndef IMGUI_DEFINE_MATH_OPERATORS
#define IMGUI_DEFINE_MATH_OPERATORS
#endif

#ifdef IMGUI_INCLUDE
#include IMGUI_INCLUDE
#else
#include <imgui.h>
#endif

#include <set>
#include <map>
#include <list>
#include <regex>
#include <array>
#include <mutex>
#include <thread>
#include <cfloat>
#include <memory>
#include <string>
#include <vector>
#include <utility>
#include <fstream>
#include <functional>
#include <unordered_map>

#pragma endregion

#pragma region IGFD API


#ifndef IGFD_API
#define IGFD_API
#endif

#pragma endregion

#pragma region Defines

#ifndef defaultSortField
#define defaultSortField FIELD_FILENAME
#endif

#ifndef defaultSortOrderFilename
#define defaultSortOrderFilename true
#endif
#ifndef defaultSortOrderType
#define defaultSortOrderType true
#endif
#ifndef defaultSortOrderSize
#define defaultSortOrderSize true
#endif
#ifndef defaultSortOrderDate
#define defaultSortOrderDate true
#endif
#ifndef defaultSortOrderThumbnails
#define defaultSortOrderThumbnails true
#endif

#ifndef MAX_FILE_DIALOG_NAME_BUFFER
#define MAX_FILE_DIALOG_NAME_BUFFER 1024
#endif

#ifndef MAX_PATH_BUFFER_SIZE
#define MAX_PATH_BUFFER_SIZE 1024
#endif

#ifndef EXT_MAX_LEVEL
#define EXT_MAX_LEVEL 10U
#endif

#pragma endregion

#pragma region IGFD NAMESPACE

namespace IGFD {

#pragma region INTERNAL

#pragma region SEARCHABLE VECTOR

template <typename T>
class SearchableVector {
private:
    std::unordered_map<T, size_t> m_Dico;
    std::vector<T> m_Array;

public:
    void clear() {
        m_Dico.clear();
        m_Array.clear();
    }

    bool empty() const {
        return m_Array.empty();
    }
    size_t size() const {
        return m_Array.size();
    }
    T& operator[](const size_t& vIdx) {
        return m_Array[vIdx];
    }
    T& at(const size_t& vIdx) {
        return m_Array.at(vIdx);
    }
    typename std::vector<T>::iterator begin() {
        return m_Array.begin();
    }
    typename std::vector<T>::const_iterator begin() const {
        return m_Array.begin();
    }
    typename std::vector<T>::iterator end() {
        return m_Array.end();
    }
    typename std::vector<T>::const_iterator end() const {
        return m_Array.end();
    }

    bool try_add(T vKey) {
        if (!exist(vKey)) {
            m_Dico[vKey] = m_Array.size();
            m_Array.push_back(vKey);
            return true;
        }
        return false;
    }

    bool try_set_existing(T vKey) {
        if (exist(vKey)) {
            auto row = m_Dico.at(vKey);
            m_Array[row] = vKey;
            return true;
        }
        return false;
    }

    bool exist(const std::string& vKey) const {
        return (m_Dico.find(vKey) != m_Dico.end());
    }
};

#pragma endregion

#pragma region Utils

class IGFD_API Utils {
public:
    struct PathStruct {
        std::string path;
        std::string name;
        std::string ext;
        bool isOk = false;
    };

public:
    static bool ImSplitter(
        bool split_vertically, float thickness, float* size1, float* size2, float min_size1, float min_size2, float splitter_long_axis_size = -1.0f);
    static bool ReplaceString(std::string& str, const std::string& oldStr, const std::string& newStr, const size_t& vMaxRecursion = 10U);
    static void AppendToBuffer(char* vBuffer, size_t vBufferLen, const std::string& vStr);
    static void ResetBuffer(char* vBuffer);
    static void SetBuffer(char* vBuffer, size_t vBufferLen, const std::string& vStr);
    static std::string UTF8Encode(const std::wstring& wstr);
    static std::wstring UTF8Decode(const std::string& str);
    static std::vector<std::string> SplitStringToVector(const std::string& vText, const char& vDelimiter, const bool& vPushEmpty);
    static std::string LowerCaseString(const std::string& vString);
    static size_t GetCharCountInString(const std::string& vString, const char& vChar);
    static size_t GetLastCharPosWithMinCharCount(const std::string& vString, const char& vChar, const size_t& vMinCharCount);
};

#pragma endregion

#pragma region FileStyle

class IGFD_API FileInfos;
class IGFD_API FileStyle {
public:
    typedef std::function<bool(const FileInfos&, FileStyle&)> FileStyleFunctor;

public:
    ImVec4 color = ImVec4(0, 0, 0, 0);
    std::string icon;
    ImFont* font = nullptr;
    IGFD_FileStyleFlags flags = 0;

public:
    FileStyle();
    FileStyle(const FileStyle& vStyle);
    FileStyle(const ImVec4& vColor, const std::string& vIcon = "", ImFont* vFont = nullptr);
};

#pragma endregion

#pragma region SearchManager

class IGFD_API FileDialogInternal;
class IGFD_API SearchManager {
public:
    std::string searchTag;
    char searchBuffer[MAX_FILE_DIALOG_NAME_BUFFER] = "";
    bool searchInputIsActive = false;

public:
    void Clear();
    void DrawSearchBar(FileDialogInternal& vFileDialogInternal);
};

#pragma endregion

#pragma region FilterInfos

class IGFD_API FilterInfos {
private:
    std::string empty_string;

public:
    std::string title;
    SearchableVector<std::string> filters;
    SearchableVector<std::string> filters_optimized;
    std::vector<std::regex> filters_regex;
    size_t count_dots = 0U;

public:
    void clear();
    bool empty() const;
    const std::string& getFirstFilter() const;
    bool regexExist(const std::string& vFilter) const;
    bool exist(const FileInfos& vFileInfos, bool vIsCaseInsensitive) const;
    void setCollectionTitle(const std::string& vTitle);
    void addFilter(const std::string& vFilter, const bool& vIsRegex);
    void addCollectionFilter(const std::string& vFilter, const bool& vIsRegex);
    std::string transformAsteriskBasedFilterToRegex(const std::string& vFilter);
};

#pragma endregion

#pragma region FilterManager

class IGFD_API FileInfos;
class IGFD_API FilterManager {
#ifdef NEED_TO_BE_PUBLIC_FOR_TESTS
public:
#else
private:
#endif
    std::vector<FilterInfos> m_ParsedFilters;
    std::unordered_map<IGFD_FileStyleFlags, std::unordered_map<std::string, std::shared_ptr<FileStyle>>> m_FilesStyle;
    std::vector<FileStyle::FileStyleFunctor> m_FilesStyleFunctors;
    FilterInfos m_SelectedFilter;

public:
    std::string dLGFilters;
    std::string dLGdefaultExt;

public:
    const FilterInfos& GetSelectedFilter() const;
    void ParseFilters(const char* vFilters);
    void SetSelectedFilterWithExt(const std::string& vFilter);
    bool m_FillFileStyle(std::shared_ptr<FileInfos> vFileInfos) const;
    void SetFileStyle(const IGFD_FileStyleFlags& vFlags, const char* vCriteria, const FileStyle& vInfos);
    void SetFileStyle(const IGFD_FileStyleFlags& vFlags,
        const char* vCriteria,
        const ImVec4& vColor,
        const std::string& vIcon,
        ImFont* vFont);
    void SetFileStyle(FileStyle::FileStyleFunctor vFunctor);
    bool GetFileStyle(const IGFD_FileStyleFlags& vFlags,
        const std::string& vCriteria,
        ImVec4* vOutColor,
        std::string* vOutIcon,
        ImFont** vOutFont);
    void ClearFilesStyle();
    bool IsCoveredByFilters(const FileInfos& vFileInfos,
        bool vIsCaseInsensitive) const;
    float GetFilterComboBoxWidth() const;
    bool DrawFilterComboBox(FileDialogInternal& vFileDialogInternal);
    std::string ReplaceExtentionWithCurrentFilterIfNeeded(const std::string& vFileName,
        IGFD_ResultMode vFlag) const;
    void SetDefaultFilterIfNotDefined();
};

#pragma endregion

#pragma region FileType

class IGFD_API FileType {
public:
    enum class ContentType {
        Invalid = -1,
        Directory = 0,
        File = 1,
        LinkToUnknown = 2,
    };

private:
    ContentType m_Content = ContentType::Invalid;
    bool m_Symlink = false;

public:
    FileType();
    FileType(const ContentType& vContentType, const bool& vIsSymlink);

    void SetContent(const ContentType& vContentType);
    void SetSymLink(const bool& vIsSymlink);

    bool isValid() const;
    bool isDir() const;
    bool isFile() const;
    bool isLinkToUnknown() const;
    bool isSymLink() const;

    bool operator==(const FileType& rhs) const;
    bool operator!=(const FileType& rhs) const;
    bool operator<(const FileType& rhs) const;
    bool operator>(const FileType& rhs) const;
};

#pragma endregion

#pragma region FileInfos

class IGFD_API FileInfos {
public:
    std::array<std::string, EXT_MAX_LEVEL> fileExtLevels;
    std::array<std::string, EXT_MAX_LEVEL> fileExtLevels_optimized;
    size_t countExtDot = 0U;
    FileType fileType;
    std::string filePath;
    std::string fileNameExt;
    std::string fileNameExt_optimized;
    size_t fileSize = 0U;
    std::string formatedFileSize;
    std::string fileModifDate;
    std::shared_ptr<FileStyle> fileStyle = nullptr;
#ifdef USE_THUMBNAILS
    IGFD_Thumbnail_Info thumbnailInfo;
#endif

public:
    bool SearchForTag(const std::string& vTag) const;
    bool SearchForExt(const std::string& vExt,
        const bool& vIsCaseInsensitive,
        const size_t& vMaxLevel = EXT_MAX_LEVEL) const;
    bool SearchForExts(const std::string& vComaSepExts,
        const bool& vIsCaseInsensitive,
        const size_t& vMaxLevel = EXT_MAX_LEVEL) const;
    bool FinalizeFileTypeParsing(const size_t& vMaxDotToExtract);
};

#pragma endregion

#pragma region FILE SYSTEM INTERFACE

class IFileSystem {
public:
    virtual ~IFileSystem() = default;
    virtual bool IsDirectoryCanBeOpened(const std::string& vName) = 0;
    virtual bool IsDirectoryExist(const std::string& vName) = 0;
    virtual bool IsFileExist(const std::string& vName) = 0;
    virtual bool CreateDirectoryIfNotExist(const std::string& vName) = 0;
    virtual IGFD::Utils::PathStruct ParsePathFileName(const std::string& vPathFileName) = 0;
    virtual std::vector<IGFD::FileInfos> ScanDirectory(const std::string& vPath) = 0;
    virtual bool IsDirectory(const std::string& vFilePathName) = 0;
    virtual std::vector<std::string> GetDrivesList() = 0;
};

#pragma endregion

#pragma region FileManager

class IGFD_API FileManager {
public:
    enum class SortingFieldEnum {
        FIELD_NONE = 0,
        FIELD_FILENAME,
        FIELD_TYPE,
        FIELD_SIZE,
        FIELD_DATE,
        FIELD_THUMBNAILS,
    };

#ifdef NEED_TO_BE_PUBLIC_FOR_TESTS
public:
#else
private:
#endif
    std::string m_CurrentPath;
    std::vector<std::string> m_CurrentPathDecomposition;
    std::vector<std::shared_ptr<FileInfos>> m_FileList;
    std::vector<std::shared_ptr<FileInfos>> m_FilteredFileList;
    std::vector<std::shared_ptr<FileInfos>> m_PathList;
    std::vector<std::shared_ptr<FileInfos>> m_FilteredPathList;
    std::vector<std::string>::iterator m_PopupComposedPath;
    std::string m_LastSelectedFileName;
    std::set<std::string> m_SelectedFileNames;
    bool m_CreateDirectoryMode = false;
    std::string m_FileSystemName;
    std::unique_ptr<IFileSystem> m_FileSystemPtr = nullptr;

public:
    bool inputPathActivated = false;
    bool drivesClicked = false;
    bool puPathClicked = false;
    char inputPathBuffer[MAX_PATH_BUFFER_SIZE] = "";
    char variadicBuffer[MAX_FILE_DIALOG_NAME_BUFFER] = "";
    char fileNameBuffer[MAX_FILE_DIALOG_NAME_BUFFER] = "";
    char directoryNameBuffer[MAX_FILE_DIALOG_NAME_BUFFER] = "";
    std::string headerFileName;
    std::string headerFileType;
    std::string headerFileSize;
    std::string headerFileDate;
#ifdef USE_THUMBNAILS
    std::string headerFileThumbnails;
    bool sortingDirection[5] = {
        defaultSortOrderFilename, defaultSortOrderType, defaultSortOrderSize, defaultSortOrderDate, defaultSortOrderThumbnails};
#else
    bool sortingDirection[4] = {
        defaultSortOrderFilename, defaultSortOrderType, defaultSortOrderSize, defaultSortOrderDate};
#endif
    SortingFieldEnum sortingField = SortingFieldEnum::FIELD_FILENAME;
    bool showDrives = false;

    std::string dLGpath;
    std::string dLGDefaultFileName;
    size_t dLGcountSelectionMax = 1U;
    bool dLGDirectoryMode = false;

    std::string fsRoot;

#ifdef NEED_TO_BE_PUBLIC_FOR_TESTS
public:
#else
private:
#endif
    static std::string m_RoundNumber(double vvalue, int n);
    static std::string m_FormatFileSize(size_t vByteSize);
    static void m_CompleteFileInfos(const std::shared_ptr<FileInfos>& FileInfos);
    void m_RemoveFileNameInSelection(const std::string& vFileName);
    void m_m_AddFileNameInSelection(const std::string& vFileName, bool vSetLastSelectionFileName);
    void m_AddFile(const FileDialogInternal& vFileDialogInternal,
        const std::string& vPath,
        const std::string& vFileName,
        const FileType& vFileType);
    void m_AddPath(const FileDialogInternal& vFileDialogInternal,
        const std::string& vPath,
        const std::string& vFileName,
        const FileType& vFileType);
    void m_ScanDirForPathSelection(const FileDialogInternal& vFileDialogInternal,
        const std::string& vPath);
    void m_OpenPathPopup(const FileDialogInternal& vFileDialogInternal,
        std::vector<std::string>::iterator vPathIter);
    void m_SetCurrentPath(std::vector<std::string>::iterator vPathIter);
    void m_ApplyFilteringOnFileList(const FileDialogInternal& vFileDialogInternal,
        std::vector<std::shared_ptr<FileInfos>>& vFileInfosList,
        std::vector<std::shared_ptr<FileInfos>>& vFileInfosFilteredList);
    void m_SortFields(const FileDialogInternal& vFileDialogInternal,
        std::vector<std::shared_ptr<FileInfos>>& vFileInfosList,
        std::vector<std::shared_ptr<FileInfos>>& vFileInfosFilteredList);

public:
    FileManager();
    bool IsComposerEmpty();
    size_t GetComposerSize();
    bool IsFileListEmpty();
    bool IsPathListEmpty();
    bool IsFilteredListEmpty();
    bool IsPathFilteredListEmpty();
    size_t GetFullFileListSize();
    std::shared_ptr<FileInfos> GetFullFileAt(size_t vIdx);
    size_t GetFilteredListSize();
    size_t GetPathFilteredListSize();
    std::shared_ptr<FileInfos> GetFilteredFileAt(size_t vIdx);
    std::shared_ptr<FileInfos> GetFilteredPathAt(size_t vIdx);
    std::vector<std::string>::iterator GetCurrentPopupComposedPath();
    bool IsFileNameSelected(const std::string& vFileName);
    std::string GetBack();
    void ClearComposer();
    void ClearFileLists();
    void ClearPathLists();
    void ClearAll();
    void ApplyFilteringOnFileList(const FileDialogInternal& vFileDialogInternal);
    void SortFields(const FileDialogInternal& vFileDialogInternal);
    void OpenCurrentPath(const FileDialogInternal& vFileDialogInternal);
    bool GetDrives();
    bool CreateDir(const std::string& vPath);
    std::string ComposeNewPath(std::vector<std::string>::iterator vIter);
    bool SetPathOnParentDirectoryIfAny();
    std::string GetCurrentPath();
    void SetCurrentPath(const std::string& vCurrentPath);
    void SetDefaultFileName(const std::string& vFileName);
    bool SelectDirectory(const std::shared_ptr<FileInfos>& vInfos);
    void SelectFileName(const FileDialogInternal& vFileDialogInternal,
        const std::shared_ptr<FileInfos>& vInfos);
    void SetCurrentDir(const std::string& vPath);
    void ScanDir(const FileDialogInternal& vFileDialogInternal,
        const std::string& vPath);

    std::string GetResultingPath();
    std::string GetResultingFileName(FileDialogInternal& vFileDialogInternal, IGFD_ResultMode vFlag);
    std::string GetResultingFilePathName(FileDialogInternal& vFileDialogInternal, IGFD_ResultMode vFlag);
    std::map<std::string, std::string> GetResultingSelection(FileDialogInternal& vFileDialogInternal, IGFD_ResultMode vFlag);

    void DrawDirectoryCreation(const FileDialogInternal& vFileDialogInternal);
    void DrawPathComposer(const FileDialogInternal& vFileDialogInternal); 

    IFileSystem* GetFileSystemInstance() {
        return m_FileSystemPtr.get();
    }
    const std::string& GetFileSystemName() {
        return m_FileSystemName;
    }
};

#pragma endregion

#pragma region FileDialogInternal

typedef void* UserDatas;
typedef std::function<void(const char*, UserDatas, bool*)> PaneFun;
class IGFD_API FileDialogInternal {
public:
    FileManager fileManager;
    FilterManager filterManager;
    SearchManager searchManager;

public:
    std::string name;
    bool showDialog = false;
    ImVec2 dialogCenterPos = ImVec2(0, 0);
    int lastImGuiFrameCount = 0;
    float footerHeight = 0.0f;
    bool canWeContinue = true;
    bool okResultToConfirm = false;
    bool isOk = false;
    bool fileInputIsActive = false;
    bool fileListViewIsActive = false;
    std::string dLGkey;
    std::string dLGtitle;
    ImGuiFileDialogFlags dLGflags = ImGuiFileDialogFlags_None;
    UserDatas dLGuserDatas = nullptr;
    PaneFun dLGoptionsPane = nullptr;
    float dLGoptionsPaneWidth = 0.0f;
    bool needToExitDialog = false;
    bool puUseCustomLocale = false;
    int localeCategory = LC_ALL;
    std::string localeBegin;
    std::string localeEnd;

public:
    void NewFrame();
    void EndFrame();
    void ResetForNewDialog();
};

#pragma endregion

#pragma endregion

#pragma region Optional Features

#pragma region ThumbnailFeature

#ifdef USE_THUMBNAILS
typedef std::function<void(IGFD_Thumbnail_Info*)> CreateThumbnailFun;
typedef std::function<void(IGFD_Thumbnail_Info*)> DestroyThumbnailFun;
#endif
class IGFD_API ThumbnailFeature {
protected:
    ThumbnailFeature();
    ~ThumbnailFeature();

    void m_NewThumbnailFrame(FileDialogInternal& vFileDialogInternal);
    void m_EndThumbnailFrame(FileDialogInternal& vFileDialogInternal);
    void m_QuitThumbnailFrame(FileDialogInternal& vFileDialogInternal);

#ifdef USE_THUMBNAILS
protected:
    enum class DisplayModeEnum { FILE_LIST = 0, THUMBNAILS_LIST, THUMBNAILS_GRID };

private:
    uint32_t m_CountFiles = 0U;
    bool m_IsWorking = false;
    std::shared_ptr<std::thread> m_ThumbnailGenerationThread = nullptr;
    std::list<std::shared_ptr<FileInfos>> m_ThumbnailFileDatasToGet;
    std::mutex m_ThumbnailFileDatasToGetMutex;
    std::list<std::shared_ptr<FileInfos>> m_ThumbnailToCreate;
    std::mutex m_ThumbnailToCreateMutex;
    std::list<IGFD_Thumbnail_Info> m_ThumbnailToDestroy;
    std::mutex m_ThumbnailToDestroyMutex;

    CreateThumbnailFun m_CreateThumbnailFun = nullptr;
    DestroyThumbnailFun m_DestroyThumbnailFun = nullptr;

protected:
    DisplayModeEnum m_DisplayMode = DisplayModeEnum::FILE_LIST;

private:
    void m_VariadicProgressBar(float fraction, const ImVec2& size_arg, const char* fmt, ...);

protected:
    void m_StartThumbnailFileDatasExtraction();
    bool m_StopThumbnailFileDatasExtraction();
    void m_ThreadThumbnailFileDatasExtractionFunc();
    void m_DrawThumbnailGenerationProgress();
    void m_AddThumbnailToLoad(const std::shared_ptr<FileInfos>& vFileInfos);
    void m_AddThumbnailToCreate(const std::shared_ptr<FileInfos>& vFileInfos);
    void m_AddThumbnailToDestroy(const IGFD_Thumbnail_Info& vIGFD_Thumbnail_Info);
    void m_DrawDisplayModeToolBar();
    void m_ClearThumbnails(FileDialogInternal& vFileDialogInternal);

public:
    void SetCreateThumbnailCallback(const CreateThumbnailFun& vCreateThumbnailFun);
    void SetDestroyThumbnailCallback(const DestroyThumbnailFun& vCreateThumbnailFun);

    void ManageGPUThumbnails();
#endif
};

#pragma endregion

#pragma region BookMarkFeature

class IGFD_API BookMarkFeature {
protected:
    BookMarkFeature();

#ifdef USE_BOOKMARK
private:
    struct BookmarkStruct {
        std::string name;

        std::string path;

        bool defined_by_code = false;
    };

private:
    ImGuiListClipper m_BookmarkClipper;
    std::vector<BookmarkStruct> m_Bookmarks;
    char m_BookmarkEditBuffer[MAX_FILE_DIALOG_NAME_BUFFER] = "";

protected:
    float m_BookmarkWidth = 200.0f;
    bool m_BookmarkPaneShown = false;

protected:
    void m_DrawBookmarkButton();
    bool m_DrawBookmarkPane(FileDialogInternal& vFileDialogInternal, const ImVec2& vSize);

public:
    std::string SerializeBookmarks(
        const bool& vDontSerializeCodeBasedBookmarks = true);
    void DeserializeBookmarks(
        const std::string& vBookmarks);
    void AddBookmark(
        const std::string& vBookMarkName,
        const std::string& vBookMarkPath);
    bool RemoveBookmark(
        const std::string& vBookMarkName);

#endif
};

#pragma endregion

#pragma region KeyExplorerFeature

class IGFD_API KeyExplorerFeature {
protected:
    KeyExplorerFeature();

#ifdef USE_EXPLORATION_BY_KEYS
private:
    bool m_LocateFileByInputChar_lastFound = false;
    ImWchar m_LocateFileByInputChar_lastChar = 0;
    float m_FlashAlpha = 0.0f;
    float m_FlashAlphaAttenInSecs = 1.0f;
    int m_LocateFileByInputChar_InputQueueCharactersSize = 0;
    size_t m_FlashedItem = 0;
    size_t m_LocateFileByInputChar_lastFileIdx = 0;

protected:
    void m_LocateByInputKey(FileDialogInternal& vFileDialogInternal);
    bool m_LocateItem_Loop(FileDialogInternal& vFileDialogInternal,
        ImWchar vC);
    void m_ExploreWithkeys(FileDialogInternal& vFileDialogInternal,
        ImGuiID vListViewID);
    void m_StartFlashItem(size_t vIdx);
    bool m_BeginFlashItem(size_t vIdx);
    static void m_EndFlashItem();
    static bool m_FlashableSelectable(const char* label,
        bool selected = false,
        ImGuiSelectableFlags flags = 0,
        bool vFlashing = false,
        const ImVec2& size = ImVec2(0, 0));

public:
    void SetFlashingAttenuationInSeconds(
        float vAttenValue);
#endif
};

#pragma endregion

#pragma endregion

#pragma region FileDialog

class IGFD_API FileDialog : public BookMarkFeature, public KeyExplorerFeature, public ThumbnailFeature {
protected:
    FileDialogInternal m_FileDialogInternal;
    ImGuiListClipper m_FileListClipper;
    ImGuiListClipper m_PathListClipper;
    float prOkCancelButtonWidth = 0.0f;

public:
    static FileDialog* Instance(FileDialog* vCopy = nullptr, bool vForce = false) {
        static FileDialog _instance;
        static FileDialog* _instance_copy = nullptr;
        if (vCopy || vForce) {
            _instance_copy = vCopy;
        }
        if (_instance_copy) {
            return _instance_copy;
        }
        return &_instance;
    }

public:
    FileDialog();
    virtual ~FileDialog();

    virtual
        void
        OpenDialog(
            const std::string& vKey,
            const std::string& vTitle,
            const char* vFilters,
            const std::string& vPath,
            const std::string& vFileName,
            const int& vCountSelectionMax = 1,
            UserDatas vUserDatas = nullptr,
            ImGuiFileDialogFlags vFlags = 0);

    void OpenDialog(
        const std::string& vKey,
        const std::string& vTitle,
        const char* vFilters,
        const std::string& vFilePathName,
        const int& vCountSelectionMax = 1,
        UserDatas vUserDatas = nullptr,
        ImGuiFileDialogFlags vFlags = 0);

    void OpenDialogWithPane(
        const std::string& vKey,
        const std::string& vTitle,
        const char* vFilters,
        const std::string& vPath,
        const std::string& vFileName,
        const PaneFun& vSidePane,
        const float& vSidePaneWidth = 250.0f,
        const int& vCountSelectionMax = 1,
        UserDatas vUserDatas = nullptr,
        ImGuiFileDialogFlags vFlags = 0);

    void OpenDialogWithPane(
        const std::string& vKey,
        const std::string& vTitle,
        const char* vFilters,
        const std::string& vFilePathName,
        const PaneFun& vSidePane,
        const float& vSidePaneWidth = 250.0f,
        const int& vCountSelectionMax = 1,
        UserDatas vUserDatas = nullptr,
        ImGuiFileDialogFlags vFlags = 0);

    bool Display(
        const std::string& vKey,
        ImGuiWindowFlags vFlags = ImGuiWindowFlags_NoCollapse,
        ImVec2 vMinSize = ImVec2(0, 0),
        ImVec2 vMaxSize = ImVec2(FLT_MAX, FLT_MAX));
    void Close();

    bool WasOpenedThisFrame(const std::string& vKey) const;
    bool WasOpenedThisFrame() const;
    bool IsOpened(const std::string& vKey) const;
    bool IsOpened() const;
    std::string GetOpenedKey() const;

    bool IsOk() const;
    std::map<std::string, std::string> GetSelection(
        IGFD_ResultMode vFlag = IGFD_ResultMode_KeepInputFile);
    std::string GetFilePathName(
        IGFD_ResultMode vFlag = IGFD_ResultMode_AddIfNoFileExt);
    std::string GetCurrentFileName(IGFD_ResultMode vFlag = IGFD_ResultMode_AddIfNoFileExt);
    std::string GetCurrentPath();
    std::string GetCurrentFilter();
    UserDatas GetUserDatas() const;

    void SetFileStyle(
        const IGFD_FileStyleFlags& vFlags,
        const char* vCriteria,
        const FileStyle& vInfos);
    void SetFileStyle(
        const IGFD_FileStyleFlags& vFlags,
        const char* vCriteria,
        const ImVec4& vColor,
        const std::string& vIcon = "",
        ImFont* vFont = nullptr);
    void SetFileStyle(FileStyle::FileStyleFunctor vFunctor);
    bool GetFileStyle(
        const IGFD_FileStyleFlags& vFlags,
        const std::string& vCriteria,
        ImVec4* vOutColor,
        std::string* vOutIcon = nullptr,
        ImFont** vOutFont = nullptr);
    void ClearFilesStyle();

    void SetLocales(
        const int& vLocaleCategory,
        const std::string& vLocaleBegin,
        const std::string& vLocaleEnd);

protected:
    void m_NewFrame();
    void m_EndFrame();
    void m_QuitFrame();

    bool m_Confirm_Or_OpenOverWriteFileDialog_IfNeeded(
        bool vLastAction, ImGuiWindowFlags vFlags);

    virtual void m_DrawHeader();
    virtual void m_DrawContent();
    virtual bool m_DrawFooter();

    virtual void m_DisplayPathPopup(ImVec2 vSize);
    virtual bool m_DrawValidationButtons();
    virtual bool m_DrawOkButton();
    virtual bool m_DrawCancelButton();
    virtual void m_DrawSidePane(float vHeight);
    virtual void m_SelectableItem(int vidx,
        std::shared_ptr<FileInfos> vInfos,
        bool vSelected,
        const char* vFmt,
        ...);
    virtual void m_DrawFileListView(ImVec2 vSize);

#ifdef USE_THUMBNAILS
    virtual void m_DrawThumbnailsListView(ImVec2 vSize);
    virtual void m_DrawThumbnailsGridView(ImVec2 vSize);
#endif

    void m_BeginFileColorIconStyle(std::shared_ptr<FileInfos> vFileInfos,
        bool& vOutShowColor,
        std::string& vOutStr,
        ImFont** vOutFont);
    void m_EndFileColorIconStyle(const bool& vShowColor, ImFont* vFont);
};

#pragma endregion

}

#pragma endregion

#endif

#pragma region IGFD_C_API

#include <stdint.h>

#if defined _WIN32 || defined __CYGWIN__
#ifdef IMGUIFILEDIALOG_NO_EXPORT
#define API
#else
#define API __declspec(dllexport)
#endif
#else
#ifdef __GNUC__
#define API __attribute__((__visibility__("default")))
#else
#define API
#endif
#endif

#ifdef __cplusplus
#define IGFD_C_API extern "C" API
typedef IGFD::UserDatas IGFDUserDatas;
typedef IGFD::PaneFun IGFDPaneFun;
typedef IGFD::FileDialog ImGuiFileDialog;
#else
#define IGFD_C_API
typedef struct ImGuiFileDialog ImGuiFileDialog;
typedef struct IGFD_Selection_Pair IGFD_Selection_Pair;
typedef struct IGFD_Selection IGFD_Selection;
#endif

struct IGFD_Selection_Pair {
    char* fileName;
    char* filePathName;
};

IGFD_C_API IGFD_Selection_Pair IGFD_Selection_Pair_Get();
IGFD_C_API void IGFD_Selection_Pair_DestroyContent(IGFD_Selection_Pair* vSelection_Pair);

struct IGFD_Selection {
    IGFD_Selection_Pair* table;
    size_t count;
};

IGFD_C_API IGFD_Selection IGFD_Selection_Get();
IGFD_C_API void IGFD_Selection_DestroyContent(IGFD_Selection* vSelection);

IGFD_C_API ImGuiFileDialog* IGFD_Create(void);
IGFD_C_API void IGFD_Destroy(ImGuiFileDialog* vContextPtr);

typedef void (*IGFD_PaneFun)(const char*, void*, bool*);

#ifdef USE_THUMBNAILS
typedef void (*IGFD_CreateThumbnailFun)(IGFD_Thumbnail_Info*);
typedef void (*IGFD_DestroyThumbnailFun)(IGFD_Thumbnail_Info*);
#endif

IGFD_C_API void IGFD_OpenDialog(
    ImGuiFileDialog* vContextPtr,
    const char* vKey,
    const char* vTitle,
    const char* vFilters,
    const char* vPath,
    const char* vFileName,
    const int vCountSelectionMax,
    void* vUserDatas,
    ImGuiFileDialogFlags vFlags);

IGFD_C_API void IGFD_OpenDialog2(
    ImGuiFileDialog* vContextPtr,
    const char* vKey,
    const char* vTitle,
    const char* vFilters,
    const char* vFilePathName,
    const int vCountSelectionMax,
    void* vUserDatas,
    ImGuiFileDialogFlags vFlags);

IGFD_C_API void IGFD_OpenDialogWithPane(
    ImGuiFileDialog* vContextPtr,
    const char* vKey,
    const char* vTitle,
    const char* vFilters,
    const char* vPath,
    const char* vFileName,
    const IGFD_PaneFun vSidePane,
    const float vSidePaneWidth,
    const int vCountSelectionMax,
    void* vUserDatas,
    ImGuiFileDialogFlags vFlags);

IGFD_C_API void IGFD_OpenDialogWithPane2(
    ImGuiFileDialog* vContextPtr,
    const char* vKey,
    const char* vTitle,
    const char* vFilters,
    const char* vFilePathName,
    const IGFD_PaneFun vSidePane,
    const float vSidePaneWidth,
    const int vCountSelectionMax,
    void* vUserDatas,
    ImGuiFileDialogFlags vFlags);

IGFD_C_API bool IGFD_DisplayDialog(
    ImGuiFileDialog* vContextPtr,
    const char* vKey,
    ImGuiWindowFlags vFlags,
    ImVec2 vMinSize,
    ImVec2 vMaxSize);

IGFD_C_API void IGFD_CloseDialog(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API bool IGFD_IsOk(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API bool IGFD_WasKeyOpenedThisFrame(
    ImGuiFileDialog* vContextPtr,
    const char* vKey);

IGFD_C_API bool IGFD_WasOpenedThisFrame(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API bool IGFD_IsKeyOpened(
    ImGuiFileDialog* vContextPtr,
    const char* vCurrentOpenedKey);

IGFD_C_API bool IGFD_IsOpened(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API IGFD_Selection IGFD_GetSelection(
    ImGuiFileDialog* vContextPtr,
    IGFD_ResultMode vMode);

IGFD_C_API char* IGFD_GetFilePathName(
    ImGuiFileDialog* vContextPtr,
    IGFD_ResultMode vMode);

IGFD_C_API char* IGFD_GetCurrentFileName(
    ImGuiFileDialog* vContextPtr,
    IGFD_ResultMode vMode);

IGFD_C_API char* IGFD_GetCurrentPath(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API char* IGFD_GetCurrentFilter(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API void* IGFD_GetUserDatas(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API void IGFD_SetFileStyle(
    ImGuiFileDialog* vContextPtr,
    IGFD_FileStyleFlags vFileStyleFlags,
    const char* vFilter,
    ImVec4 vColor,
    const char* vIconText,
    ImFont* vFont);

IGFD_C_API void IGFD_SetFileStyle2(
    ImGuiFileDialog* vContextPtr,
    IGFD_FileStyleFlags vFileStyleFlags,
    const char* vFilter,
    float vR,
    float vG,
    float vB,
    float vA,
    const char* vIconText,
    ImFont* vFont);

IGFD_C_API bool IGFD_GetFileStyle(ImGuiFileDialog* vContextPtr,
    IGFD_FileStyleFlags vFileStyleFlags,
    const char* vFilter,
    ImVec4* vOutColor,
    char** vOutIconText,
    ImFont** vOutFont);

IGFD_C_API void IGFD_ClearFilesStyle(
    ImGuiFileDialog* vContextPtr);

IGFD_C_API void SetLocales(
    ImGuiFileDialog* vContextPtr,
    const int vCategory,
    const char* vBeginLocale,
    const char* vEndLocale);

#ifdef USE_EXPLORATION_BY_KEYS
IGFD_C_API void IGFD_SetFlashingAttenuationInSeconds(
    ImGuiFileDialog* vContextPtr,
    float vAttenValue);
#endif

#ifdef USE_BOOKMARK
IGFD_C_API char* IGFD_SerializeBookmarks(
    ImGuiFileDialog* vContextPtr,
    bool vDontSerializeCodeBasedBookmarks);

IGFD_C_API void IGFD_DeserializeBookmarks(
    ImGuiFileDialog* vContextPtr,
    const char* vBookmarks);

IGFD_C_API void IGFD_AddBookmark(
    ImGuiFileDialog* vContextPtr,
    const char* vBookMarkName,
    const char* vBookMarkPath);

IGFD_C_API void IGFD_RemoveBookmark(
    ImGuiFileDialog* vContextPtr,
    const char* vBookMarkName);
#endif

#ifdef USE_THUMBNAILS
IGFD_C_API void SetCreateThumbnailCallback(
    ImGuiFileDialog* vContextPtr,
    IGFD_CreateThumbnailFun vCreateThumbnailFun);

IGFD_C_API void SetDestroyThumbnailCallback(
    ImGuiFileDialog* vContextPtr,
    IGFD_DestroyThumbnailFun vDestroyThumbnailFun);

IGFD_C_API void ManageGPUThumbnails(
    ImGuiFileDialog* vContextPtr);
#endif

#pragma endregion
