%% GEN_HW_VECTORS  Export everything the Verilog simulation needs
%
% Writes, into ../data/ and ../data/weights/ :
%
%   images_data.txt   1593 lines x 256 chars   pixel 1 leftmost
%   labels_data.txt   1593 lines x  10 chars   class 0 leftmost (one-hot)
%   w12_fixed_binary.txt  5120 lines x WL bits  two's complement
%   w23_fixed_binary.txt   200 lines x WL bits
%   b12_fixed_binary.txt    20 lines x WL bits
%   b23_fixed_binary.txt    10 lines x WL bits
%
% TWO THINGS THIS SCRIPT FIXES
%
% 1. Test-split alignment.
%    The vectors are exported from semeion_data_randomized.mat -- the SAME
%    ordering training.m used.  The earlier input.m exported straight from
%    semeion.csv, which is sorted by digit; rows 1100..1592 of that file are
%    almost entirely 8s and 9s and overlap the training set, so any accuracy
%    measured against them is meaningless.  Exporting from the randomised
%    ordering makes hardware rows 1100..1592 exactly the 493 images MATLAB
%    scores, which is what lets the RTL and MATLAB numbers be compared.
%
% 2. Weight ordering.
%    MATLAB serialises a matrix in COLUMN-MAJOR order, so w12(:) yields
%    w12(1,1), w12(2,1), ... w12(20,1), w12(1,2), ...  The RTL addresses
%    w12_mem[j*N_HID + i] to match, so the two agree without transposing.
%
% Run from the matlab/ directory.

clear; clc;

addpath(pwd);

WL = 8;      % word length  -- set from the bit_sweep.m result
FL = 5;      % fraction bits

outd = '../data';
outw = '../data/weights';
if ~exist(outd, 'dir'), mkdir(outd); end
if ~exist(outw, 'dir'), mkdir(outw); end

%% ---- data (randomised ordering, matching training) ---------------------
S = load('semeion_data_randomized.mat');
fn = fieldnames(S);
data = S.(fn{1});

[nrows, ncols] = size(data);
assert(ncols == 266, 'expected 266 columns (256 pixels + 10 one-hot labels)');
fprintf('Loaded %d x %d randomised dataset\n', nrows, ncols);

images = data(:, 1:256);
labels = data(:, 257:266);

% images are already binary 0/1; guard against any float residue
images = double(images > 0.5);

fid = fopen(fullfile(outd, 'images_data.txt'), 'w');
for i = 1:nrows
    fprintf(fid, '%s\n', sprintf('%d', images(i, :)));
end
fclose(fid);

fid = fopen(fullfile(outd, 'labels_data.txt'), 'w');
for i = 1:nrows
    fprintf(fid, '%s\n', sprintf('%d', labels(i, :)));
end
fclose(fid);

fprintf('Wrote images_data.txt and labels_data.txt (%d rows)\n', nrows);

%% ---- weights and biases ------------------------------------------------
P = load('trained_params.mat', 'w12', 'w23', 'b12', 'b23');

write_tc(fullfile(outw, 'w12_fixed_binary.txt'), quant_int(P.w12, WL, FL), WL);
write_tc(fullfile(outw, 'w23_fixed_binary.txt'), quant_int(P.w23, WL, FL), WL);
write_tc(fullfile(outw, 'b12_fixed_binary.txt'), quant_int(P.b12, WL, FL), WL);
write_tc(fullfile(outw, 'b23_fixed_binary.txt'), quant_int(P.b23, WL, FL), WL);

fprintf('Wrote s%d.%d weight/bias files to %s\n', WL, FL, outw);

%% ---- report the saturation rate, which justifies the chosen range ------
for nm = {'w12','w23','b12','b23'}
    x = P.(nm{1});
    lim = 2^(WL-1-FL);
    frac = 100 * mean(abs(x(:)) >= lim);
    fprintf('  %-4s : %5.2f %% of values saturate at +-%g\n', nm{1}, frac, lim);
end

%% ------------------------------------------------------------------------
function write_tc(fname, q, WL)
%WRITE_TC  Write integers as WL-bit two's-complement binary, one per line,
%          in MATLAB column-major order.
    v = q(:);
    fid = fopen(fname, 'w');
    for k = 1:numel(v)
        x = v(k);
        if x < 0
            x = x + 2^WL;          % two's complement wrap
        end
        fprintf(fid, '%s\n', dec2bin(x, WL));
    end
    fclose(fid);
end
