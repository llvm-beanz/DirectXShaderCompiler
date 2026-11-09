// RUN: %dxc -T cs_6_0 -E main -HV 202x %s | FileCheck %s
// RUN: %dxc -T cs_6_0 -E main -HV 202x -Od %s | FileCheck %s

// CHECK-NOT: llvm.string.to.offset
// CHECK: call void @dx.op.bufferStore.i32(i32 69, %dx.types.Handle {{.*}}, i32 0, i32 undef, i32 1,
// CHECK: call void @dx.op.bufferStore.i32(i32 69, %dx.types.Handle {{.*}}, i32 4, i32 undef, i32 1,
// CHECK: call void @dx.op.bufferStore.i32(i32 69, %dx.types.Handle {{.*}}, i32 8, i32 undef, i32 7,
// CHECK-NOT: llvm.string.to.offset

RWByteAddressBuffer Output : register(u0);

uint StringOffset(string Text) {
  return __builtin_hlsl_string_to_offset(Text);
}

[numthreads(1, 1, 1)]
void main() {
  Output.Store(0, StringOffset("hello"));
  Output.Store(4, StringOffset("hello"));
  Output.Store(8, StringOffset(""));
}
