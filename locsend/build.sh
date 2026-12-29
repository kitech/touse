#!/usr/bin/env bash
# Build the pure C3 static library plus a V/TCC-compatible object.
#
# C3 compile flags are chosen for maximum linker compatibility:
#   -O0                     required (safe, no optimizations, fast iteration)
#   -g0                     no debug sections (TCC's loader dislikes large .debug_* relocs)
#   --reloc=none            no PIC/GOT relocations
#   --function-sections=no  avoid thousands of COMDAT .text.* sections
#   --data-sections=no      avoid thousands of COMDAT .data.*/.rodata.* sections
#
# V's bundled TCC linker still needs a small compatibility pass on C3's LLVM object:
#  1. C3 emits each `tlocal` variable in its own COMDAT section (`.tdata.<sym>`
#     for initialized ones, `.tbss.<sym>` for zero-initialized ones). TCC's
#     `layout_sections` does not advance the TLS address for SHT_NOBITS SHF_TLS
#     sections, so multiple `.tbss.<sym>` sections would be overlaid at the same
#     `%fs` offset. Turning those tiny `.tbss.<sym>` sections into PROGBITS
#     `.tdata.<sym>` sections gives every TLS variable a distinct offset.
#  2. TCC relaxes `R_X86_64_TLSGD` using `sym->st_value - sec->sh_addr`, which
#     misses the TLS block size. Convert the standard 16-byte TLSGD sequence
#     into a local-exec sequence with `R_X86_64_TPOFF32`, the relocation TCC
#     computes as `val - s1->tls_end` (matching ld.so's TLS block layout).
#  3. C3 puts dynamic-dispatch constructors in `.init_array.1` / `.init_array.101`;
#     TCC only runs plain `.init_array`. Merge them with objcopy.
set -euo pipefail
cd "$(dirname "$0")"

c3c build locsend -O0 -g0 --reloc=none --function-sections=no --data-sections=no

rm -rf build/.tcc_pack
mkdir -p build/.tcc_pack
(
  cd build/.tcc_pack
  mkdir -p build/obj/linux-x64
  ar x ../locsend.a

  perl -e '
    use strict; use warnings;
    my $file = "build/obj/linux-x64/locsend.o";
    open my $fh, "+<:raw", $file or die $!;
    local $/; my $d = <$fh>;
    my ($shoff, $shentsize, $shnum, $shstrndx) = unpack("x40 Q< x10 v v v", $d);
    my @sec;
    for my $i (0 .. $shnum - 1) {
      my $o = $shoff + $i * $shentsize;
      my ($name,$type,$flags,$addr,$off,$size,$link,$info,$align,$entsize)
        = unpack("V V Q< Q< Q< Q< V V Q< Q<", substr($d, $o, 64));
      push @sec, { name=>$name, type=>$type, flags=>$flags, addr=>$addr,
                   off=>$off, size=>$size, link=>$link, info=>$info,
                   align=>$align, entsize=>$entsize };
    }
    my $st = $sec[$shstrndx];
    for (@sec) { $_->{nm} = substr($d, $st->{off} + $_->{name}, 200) =~ s/\0.*//r; }

    # 1. Convert zero-initialized COMDAT `.tbss.<sym>` sections to PROGBITS so
    #    TCC lays them out sequentially instead of overlaid at one address.
    #    The section names stay untouched (appending to .shstrtab would collide
    #    with the section header table immediately following it).
    my $end = length($d);
    my $converted = 0;
    for my $idx (0 .. $#sec) {
      my $s = $sec[$idx];
      next unless $s->{type} == 8 && $s->{nm} =~ /^\.tbss\..+/; # SHT_NOBITS
      my $align = $s->{align} || 1;
      $end = ($end + $align - 1) & ~($align - 1);
      $s->{off} = $end;
      $end += $s->{size};
      substr($d, $s->{off}, $s->{size}, "\0" x $s->{size});
      $s->{type} = 1; # SHT_PROGBITS
      substr($d, $shoff + $idx * $shentsize + 4, 4, pack("V", 1));
      substr($d, $shoff + $idx * $shentsize + 24, 8, pack("Q<", $s->{off}));
      $converted++;
    }
    die "expected 2 C3 .tbss.<sym> sections" unless $converted == 2;

    # 2. Relax R_X86_64_TLSGD (19) into local-exec TPOFF32 (23).
    my $expected = pack("C*", 0x66,0x48,0x8d,0x3d, 0,0,0,0,
                              0x66,0x66,0x48,0xe8, 0,0,0,0);
    my $replace  = pack("C*", 0x64,0x48,0x8b,0x04,0x25, 0,0,0,0,
                              0x48,0x8d,0x80, 0,0,0,0);
    my $count = 0;
    for my $idx (0 .. $#sec) {
      my $s = $sec[$idx];
      next unless $s->{type} == 4; # SHT_RELA
      next unless ($sec[$s->{info}]->{flags} & 4); # SHF_EXECINSTR
      my $target = $sec[$s->{info}];
      my @keep;
      my $n = int($s->{size} / 24);
      for (my $i = 0; $i < $n; $i++) {
        my $ro = $s->{off} + $i * 24;
        my $entry = substr($d, $ro, 24);
        my ($r_off, $r_info, $r_add) = unpack("Q< Q< q<", $entry);
        my $rtype = $r_info & 0xffffffff;
        my $rsym  = $r_info >> 32;
        if ($rtype == 19) {
          my $p = $r_off - 4;
          die "TLSGD without following PLT32" if $i + 1 >= $n;
          my ($n_off, $n_info) = unpack("Q< Q<", substr($d, $ro + 24, 16));
          die "unexpected TLSGD sequence" if $n_off != $p + 12 || ($n_info & 0xffffffff) != 4;
          my $po = $target->{off} + $p;
          die "unexpected TLSGD bytes" unless substr($d, $po, 16) eq $expected;
          substr($d, $po, 16, $replace);
          push @keep, pack("Q< Q< q<", $n_off, ($rsym << 32) | 23, 0);
          $i++;
          $count++;
        } else {
          push @keep, $entry;
        }
      }
      my $new_size = scalar(@keep) * 24;
      substr($d, $s->{off}, $new_size, join("", @keep));
      substr($d, $s->{off} + $new_size, $s->{size} - $new_size,
             "\0" x ($s->{size} - $new_size));
      substr($d, $shoff + $idx * $shentsize + 32, 8, pack("Q<", $new_size));
    }
    seek $fh, 0, 0; print $fh $d; close $fh;
    print "converted $converted COMDAT tbss sections, relaxed $count TLSGD sequences\n";
  ' build/obj/linux-x64/locsend.o

  objcopy \
    --rename-section .init_array.1=.init_array \
    --rename-section .init_array.101=.init_array \
    build/obj/linux-x64/locsend.o
  rm -f ../locsend_tcc.o
  cp build/obj/linux-x64/locsend.o ../locsend_tcc.o
)
rm -rf build/.tcc_pack
