//go:build windows

// `make vulkan-canary` builds this for 32- and 64-bit Windows and runs it through Rum. It writes
// PASS, or why it failed, to the file named by its argument.
// It opens no window: it creates a Vulkan device with the extensions games need, then writes to
// mapped memory and reads it back. 32-bit programs depend on Wine getting that memory below 4 GB,
// which some MoltenVK builds refuse.
package main

import (
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

const (
	bufferSize          = 65536
	hostVisibleCoherent = 0x2 | 0x4
)

type instanceInfo struct {
	sType          uint32
	next           unsafe.Pointer
	flags          uint32
	app            unsafe.Pointer
	layerCount     uint32
	layers         unsafe.Pointer
	extensionCount uint32
	extensions     unsafe.Pointer
}

type queueInfo struct {
	sType      uint32
	next       unsafe.Pointer
	flags      uint32
	family     uint32
	count      uint32
	priorities *float32
}

type deviceInfo struct {
	sType          uint32
	next           unsafe.Pointer
	flags          uint32
	queueCount     uint32
	queues         *queueInfo
	layerCount     uint32
	layers         unsafe.Pointer
	extensionCount uint32
	extensions     unsafe.Pointer
	features       unsafe.Pointer
}

// The explicit padding matches C, which aligns 64-bit fields to 8 bytes on 32-bit Windows too.
type bufferInfo struct {
	sType       uint32
	next        unsafe.Pointer
	flags       uint32
	_           uint32
	size        uint64
	usage       uint32
	sharing     uint32
	familyCount uint32
	families    unsafe.Pointer
}

type memoryRequirements struct {
	size, alignment uint64
	typeBits        uint32
	_               uint32
}

type allocateInfo struct {
	sType     uint32
	next      unsafe.Pointer
	size      uint64
	typeIndex uint32
	_         uint32
}

type memoryProperties struct {
	typeCount uint32
	types     [32]struct{ flags, heap uint32 }
	heapCount uint32
	heaps     [16]struct {
		size  uint64
		flags uint32
		_     uint32
	}
}

var vulkan = syscall.NewLazyDLL("vulkan-1.dll")

// Everything Vulkan gets a pointer to lives here: Go may move variables on a function's stack while
// Vulkan still writes to their old address, which made the 64-bit probe crash now and then.
var (
	instance, gpu, device uintptr
	gpuCount              = uint32(1)
	priority              = float32(1)
	extensions            = names("VK_KHR_surface", "VK_KHR_win32_surface")
	deviceExtensions      = names("VK_KHR_swapchain")
	instanceCreate        = instanceInfo{sType: 1, extensionCount: 2, extensions: unsafe.Pointer(&extensions[0])}
	queue                 = queueInfo{sType: 2, count: 1, priorities: &priority}
	deviceCreate          = deviceInfo{sType: 3, queueCount: 1, queues: &queue,
		extensionCount: 1, extensions: unsafe.Pointer(&deviceExtensions[0])}
	vertexBuffer   = bufferInfo{sType: 12, size: bufferSize, usage: 0x80}
	allocate       = allocateInfo{sType: 5, typeIndex: 32}
	buffer, memory uint64
	needs          memoryRequirements
	properties     memoryProperties
	mapped         *[bufferSize]byte
)

func call(name string, args ...uintptr) int32 {
	result, _, _ := vulkan.NewProc(name).Call(args...)
	return int32(result)
}

func must(name string, args ...uintptr) {
	if result := call(name, args...); result != 0 {
		fail("%s returned %d", name, result)
	}
}

func fail(format string, args ...any) {
	report(fmt.Sprintf(format, args...))
	os.Exit(1)
}

func report(result string) {
	fmt.Println(result)
	if len(os.Args) > 1 {
		if err := os.WriteFile(os.Args[1], []byte(result), 0600); err != nil {
			panic(err)
		}
	}
}

// wide passes a 64-bit value: one argument on 64-bit Windows, two on 32-bit.
func wide(value uint64) []uintptr {
	if unsafe.Sizeof(uintptr(0)) == 8 {
		return []uintptr{uintptr(value)}
	}
	return []uintptr{uintptr(uint32(value)), uintptr(uint32(value >> 32))}
}

func join(groups ...[]uintptr) []uintptr {
	var all []uintptr
	for _, group := range groups {
		all = append(all, group...)
	}
	return all
}

func names(values ...string) []*byte {
	var result []*byte
	for _, value := range values {
		pointer, _ := syscall.BytePtrFromString(value)
		result = append(result, pointer)
	}
	return result
}

func main() {
	if err := vulkan.Load(); err != nil {
		fail("%v", err)
	}

	must("vkCreateInstance", uintptr(unsafe.Pointer(&instanceCreate)), 0, uintptr(unsafe.Pointer(&instance)))
	result := call("vkEnumeratePhysicalDevices", instance,
		uintptr(unsafe.Pointer(&gpuCount)), uintptr(unsafe.Pointer(&gpu)))
	if result < 0 || gpuCount == 0 { // 5, VK_INCOMPLETE, only means there are more devices.
		fail("vkEnumeratePhysicalDevices returned %d with %d devices", result, gpuCount)
	}
	must("vkCreateDevice", gpu, uintptr(unsafe.Pointer(&deviceCreate)), 0, uintptr(unsafe.Pointer(&device)))
	must("vkCreateBuffer", device, uintptr(unsafe.Pointer(&vertexBuffer)), 0, uintptr(unsafe.Pointer(&buffer)))

	call("vkGetBufferMemoryRequirements",
		join([]uintptr{device}, wide(buffer), []uintptr{uintptr(unsafe.Pointer(&needs))})...)
	call("vkGetPhysicalDeviceMemoryProperties", gpu, uintptr(unsafe.Pointer(&properties)))
	allocate.size = needs.size
	for index := uint32(0); index < properties.typeCount; index++ {
		if needs.typeBits&(1<<index) != 0 && properties.types[index].flags&hostVisibleCoherent == hostVisibleCoherent {
			allocate.typeIndex = index
			break
		}
	}
	if allocate.typeIndex == 32 {
		fail("no memory type programs can write to")
	}
	must("vkAllocateMemory", device, uintptr(unsafe.Pointer(&allocate)), 0, uintptr(unsafe.Pointer(&memory)))
	must("vkBindBufferMemory", join([]uintptr{device}, wide(buffer), wide(memory), wide(0))...)

	must("vkMapMemory", join([]uintptr{device}, wide(memory), wide(0), wide(bufferSize),
		[]uintptr{0, uintptr(unsafe.Pointer(&mapped))})...)
	if mapped == nil {
		fail("vkMapMemory returned no address")
	}
	for index := range mapped {
		mapped[index] = byte(index * 7)
	}
	for index := range mapped {
		if mapped[index] != byte(index*7) {
			fail("mapped memory lost byte %d", index)
		}
	}
	report("PASS")
}
