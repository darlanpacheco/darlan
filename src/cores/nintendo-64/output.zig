const vulkan = @import("vulkan");
const vk = @import("vk.zig");

pub const FORMAT: vulkan.VkFormat = vulkan.VK_FORMAT_B8G8R8A8_UNORM;

pub var image: vulkan.VkImage = null;
pub var view: vulkan.VkImageView = null;
pub var width: u32 = 0;
pub var height: u32 = 0;

var current: vk.Image = undefined;

pub fn stop() void {
    if (image != null) {
        vk.destroy_image(current);
        image = null;
        view = null;
    }
}

pub fn ensure(new_width: u32, new_height: u32) void {
    if (image != null and width == new_width and height == new_height) {
        return;
    }

    stop();

    current = vk.create_image(new_width, new_height, FORMAT, vulkan.VK_IMAGE_USAGE_SAMPLED_BIT | vulkan.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT, vulkan.VK_IMAGE_VIEW_TYPE_2D);
    image = current.handle;
    view = current.view;
    width = new_width;
    height = new_height;
}
