// RUN: %dxc -T lib_6_3 -HV 2018 -default-linkage external %s | FileCheck %s -check-prefixes=CHECK,DEFAULT
// RUN: %dxc -T lib_6_3 -HV 2018 -default-linkage external -enable-16bit-types %s | FileCheck %s -check-prefixes=CHECK,NATIVE
// RUN: %dxc -T lib_6_3 -HV 202x -default-linkage external %s | FileCheck %s -check-prefixes=CHECK,DEFAULT
// RUN: %dxc -T lib_6_3 -HV 202x -default-linkage external -enable-16bit-types %s | FileCheck %s -check-prefixes=CHECK,NATIVE

// CHECK-LABEL: define {{.*}} @"\01?divide_signed@@
// DEFAULT: sdiv i32
// NATIVE: sdiv i16
short divide_signed(short a, short b) {
  return a / b;
}

// CHECK-LABEL: define {{.*}} @"\01?divide_unsigned@@
// DEFAULT: udiv i32
// NATIVE: udiv i16
unsigned short divide_unsigned(unsigned short a, unsigned short b) {
  return a / b;
}

// CHECK-LABEL: define {{.*}} @"\01?extend_signed@@
// NATIVE: sext i16 {{.*}} to i32
// CHECK: ret i32
int extend_signed(short a) {
  return a;
}

// CHECK-LABEL: define {{.*}} @"\01?extend_unsigned@@
// NATIVE: zext i16 {{.*}} to i32
// CHECK: ret i32
uint extend_unsigned(unsigned short a) {
  return a;
}

// CHECK-LABEL: define {{.*}} @"\01?construct_signed@@
// DEFAULT: ret i32
// NATIVE: trunc i32 {{.*}} to i16
// NATIVE: ret i16
short construct_signed(int a) {
  return short(a);
}

// CHECK-LABEL: define {{.*}} @"\01?cast_unsigned@@
// DEFAULT: ret i32
// NATIVE: trunc i32 {{.*}} to i16
// NATIVE: ret i16
unsigned short cast_unsigned(uint a) {
  return (unsigned short)a;
}

// CHECK-LABEL: define {{.*}} @"\01?add_vectors@@
// DEFAULT: add i32
// NATIVE: add i16
vector<short, 2> add_vectors(vector<short, 2> a, vector<short, 2> b) {
  return a + b;
}

// CHECK-LABEL: define {{.*}} @"\01?divide_matrices@@
// DEFAULT: udiv i32
// NATIVE: udiv i16
matrix<unsigned short, 2, 3> divide_matrices(matrix<unsigned short, 2, 3> a,
                                           matrix<unsigned short, 2, 3> b) {
  return a / b;
}
