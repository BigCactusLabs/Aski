#!/usr/bin/perl
# Whole-tree process sampler: every ~100 ms, record max RSS per pid with its
# executable name and -module-name / primary output hint. Stops when $ARGV[0] exists.
use strict; use Time::HiRes qw(time sleep);
my ($stop, $out) = @ARGV; my %p; my $t0 = time; my $n = 0;
while (!-e $stop && $n < 20000) {
  $n++; my $t = time - $t0;
  open(my $ps, '-|', 'ps', '-axww', '-o', 'pid=,ppid=,rss=,command=') or die;
  while (my $l = <$ps>) {
    next unless $l =~ /^\s*(\d+)\s+(\d+)\s+(\d+)\s+(\S+)(.*)$/;
    my ($pid,$ppid,$rss,$exe,$args) = ($1,$2,$3,$4,$5);
    next unless $exe =~ /swift|clang|ld|SWBBuild|xcrun|python|perl/ || $rss > 200000;
    next if $exe =~ /pssample/;
    my $base = $exe; $base =~ s{.*/}{};
    my $mod = ($args =~ /-module-name\s+(\S+)/) ? $1 : '';
    my $kind = '';
    $kind = 'emit-module' if $args =~ /-emit-module\b/ && $args !~ /-c\b/;
    $kind = 'compile' if $args =~ /\s-c\s/;
    $kind = 'explicit-pcm' if $args =~ /-emit-pcm/;
    $kind = 'compile-interface' if $args =~ /-compile-module-from-interface|-explicit-interface-module-build/;
    $kind = 'link' if $base eq 'ld' || $base eq 'clang' && $args =~ /-o\s\S*\/aski(\s|$)/;
    my $np = () = $args =~ /-primary-file/g;
    my $k = $pid;
    if (!$p{$k}) { $p{$k} = {pid=>$pid,ppid=>$ppid,exe=>$base,mod=>$mod,kind=>$kind,np=>$np,max=>0,first=>$t,args=>substr($args,0,300)}; }
    $p{$k}{max} = $rss if $rss > $p{$k}{max}; $p{$k}{last} = $t;
  }
  close $ps; sleep 0.1;
}
open(my $o, '>', $out) or die;
print $o join("\t", qw(pid ppid exe module kind primaries max_rss_kib first_s last_s)), "\n";
for my $r (sort { $b->{max} <=> $a->{max} } values %p) {
  print $o join("\t", @$r{qw(pid ppid exe mod kind np max)}, sprintf('%.2f',$r->{first}), sprintf('%.2f',$r->{last}||$r->{first})), "\n";
}
