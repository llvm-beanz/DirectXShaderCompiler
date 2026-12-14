// RUN: %dxc -T lib_6_3 -HV 2021 -verify %s
// RUN: %dxc -T lib_6_3 -HV 2021 -enable-16bit-types -verify %s

#if !__has_feature(hlsl_short)
#error short must be reported as a supported HLSL feature
#endif
#if !__has_extension(hlsl_short)
#error short must be reported as a supported HLSL extension
#endif

typedef short Short;
typedef unsigned short UShort;

struct Shorts {
  short s;
  short int si;
  int short is;
  unsigned short us;
  unsigned short int usi;
  short unsigned su;
  short int unsigned siu;
  unsigned int short uis;
  Short signed_array[2];
  UShort unsigned_array[2];
};

Short casts(UShort a) {
  short s = short(a);
  short int si = (short int)a;
  unsigned short us = (unsigned short)s;
  unsigned short int usi = (unsigned short int)si;
  Short t = Short(us);
  UShort u = UShort(usi);
  return s + si + short(us) + short(usi) + t + short(u);
}

short float bad_float; // expected-error {{'short float' is invalid}}
short short bad_duplicate; // expected-warning {{duplicate 'short' declaration specifier}}
unsigned missing_type; // expected-error {{'unspecified' cannot be signed or unsigned}} expected-error {{HLSL requires a type specifier for all declarations}}
