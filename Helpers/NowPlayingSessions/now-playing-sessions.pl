#!/usr/bin/perl
# SPDX-License-Identifier: MIT
# Loads the NowPlayingSessions framework into perl and prints the sessions as JSON.
# Usage: now-playing-sessions.pl <NowPlayingSessions.framework>
use strict;
use warnings;
use DynaLoader;

my $framework = shift or die "usage: $0 <framework>\n";
my $library = DynaLoader::dl_load_file("$framework/NowPlayingSessions", 0)
    or die "load: " . DynaLoader::dl_error() . "\n";
my $symbol = DynaLoader::dl_find_symbol($library, "sessions_list") or die "no sessions_list\n";
DynaLoader::dl_install_xsub("main::sessions_list", $symbol);
&sessions_list();
