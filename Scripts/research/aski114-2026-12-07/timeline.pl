#!/usr/bin/perl
# every ~50 ms: elapsed, swift-build RSS (KiB), active swift-frontend modules (kind)
use strict; use Time::HiRes qw(time sleep);
my ($stop,$out)=@ARGV; my $t0=time; my $n=0; open(my $o,'>',$out) or die;
while(!-e $stop && $n<6000){ $n++;
  open(my $ps,'-|','ps','-axww','-o','pid=,rss=,command=') or die; my ($sb,@fe)=(0);
  while(my $l=<$ps>){ next unless $l=~/^\s*(\d+)\s+(\d+)\s+(\S+)(.*)$/; my($pid,$rss,$exe,$a)=($1,$2,$3,$4);
    if($exe=~m{/swift-build$}){ $sb=$rss if $rss>$sb; }
    elsif($exe=~m{swift-frontend$}){ my $m=($a=~/-module-name\s+(\S+)/)?$1:'?'; my $k=($a=~/-emit-module\b/ && $a!~/\s-c\s/)?'E':'C'; push @fe,"$m:$k"; } }
  close $ps; my %c; $c{$_}++ for @fe;
  printf $o "%.2f\t%d\t%s\n", time-$t0, $sb, join(',', map {"$_*$c{$_}"} sort keys %c);
  sleep 0.05; }
