// Read-only: print each USB device's configuration power fields (bmAttributes, bMaxPower).
#include <stdio.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOCFPlugIn.h>
#include <IOKit/usb/IOUSBLib.h>
int main(void) {
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &it)) return 1;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        io_name_t name; IORegistryEntryGetName(s, name);
        IOCFPlugInInterface **plug = NULL; SInt32 score;
        if (IOCreatePlugInInterfaceForService(s, kIOUSBDeviceUserClientTypeID, kIOCFPlugInInterfaceID, &plug, &score) || !plug) { IOObjectRelease(s); continue; }
        IOUSBDeviceInterface **dev = NULL;
        (*plug)->QueryInterface(plug, CFUUIDGetUUIDBytes(kIOUSBDeviceInterfaceID), (LPVOID *)&dev);
        IODestroyPlugInInterface(plug);
        if (!dev) { IOObjectRelease(s); continue; }
        UInt16 vid = 0, pid = 0; UInt32 loc = 0;
        (*dev)->GetDeviceVendor(dev, &vid); (*dev)->GetDeviceProduct(dev, &pid); (*dev)->GetLocationID(dev, &loc);
        IOUSBConfigurationDescriptorPtr cd = NULL;
        if ((*dev)->GetConfigurationDescriptorPtr(dev, 0, &cd) == kIOReturnSuccess && cd) {
            UInt8 a = cd->bmAttributes;
            printf("%-22s %04x:%04x loc 0x%08x  %s-powered  remote-wake=%d  bMaxPower=%u mA (as USB2 units)\n",
                   name, vid, pid, (unsigned)loc, (a & 0x40) ? "self" : "bus", (a >> 5) & 1, cd->MaxPower * 2);
        } else printf("%-22s %04x:%04x loc 0x%08x  (no config descriptor)\n", name, vid, pid, (unsigned)loc);
        (*dev)->Release(dev); IOObjectRelease(s);
    }
    return 0;
}
