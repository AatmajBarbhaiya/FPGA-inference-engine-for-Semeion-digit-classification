%% BIT_SWEEP  Precision sweep to find the optimum word length / fraction split
%
% Deliverable: "Sweep the bit-precision to find the optimum bit-width in terms
%               of accuracy and area."
%
% For every (WL, FL) pair the script runs the bit-exact fixed-point model over
% the held-out test set and records:
%
%   * test accuracy                          (from inference_fixed)
%   * a first-order area proxy               (see notes below)
%
% AREA PROXY -- read this before quoting the numbers
%   Real area comes from Genus (asic/reports/area.rpt).  The proxy here is used
%   only to RANK candidate precisions before committing to a synthesis run:
%
%     param storage bits = (20*256 + 10*20 + 20 + 10) * WL = 5350 * WL
%     layer-2 multipliers = 10 multipliers of (ACC_W x WL)
%     ACC_W = WL + ceil(log2(N_IN+1)) = WL + 9
%
%   Layer 1 contributes no multipliers at all because the image is binary,
%   so it scales only with WL through the adders and the weight ROM.
%
% Outputs
%   results/bit_sweep.csv   full table
%   results/bit_sweep.png   accuracy-vs-WL and area-vs-WL curves
%
% Run from the matlab/ directory.

clear; clc;

addpath(pwd);

%% ---- load data and the trained floating-point parameters ----------------
S = load('semeion_data_randomized.mat');   % same ordering used for training
fn = fieldnames(S);
data = S.(fn{1});

traind = 1100;
testd  = 493;
test_data = data(traind + (1:testd), :);

P = load('trained_params.mat', 'w12', 'w23', 'b12', 'b23');
w12 = P.w12;  w23 = P.w23;  b12 = P.b12;  b23 = P.b23;

%% ---- floating-point baseline -------------------------------------------
acc_float = inference(test_data, testd, w12, w23, b12, b23);
fprintf('Floating-point baseline test accuracy : %.2f %%\n\n', acc_float);

%% ---- sweep --------------------------------------------------------------
WL_list = 4:16;
N_IN    = 256;

rows = {};
fprintf('%4s %4s %10s %12s %10s\n', 'WL', 'FL', 'Acc(%)', 'AreaProxy', 'Loss(%)');
fprintf('%s\n', repmat('-', 1, 46));

best = struct('acc', -1, 'WL', NaN, 'FL', NaN, 'area', Inf);

for WL = WL_list
    % Sweep the binary point across the useful range for this word length.
    % At least 1 integer bit + 1 sign bit must remain.
    for FL = 1:(WL-2)

        acc = inference_fixed(test_data, testd, w12, w23, b12, b23, WL, FL);

        ACC_W = WL + ceil(log2(N_IN + 1));
        area  = 5350*WL + 10*ACC_W*WL;      % proxy, see header

        rows(end+1, :) = {WL, FL, acc, area, acc_float - acc}; %#ok<SAGROW>

        fprintf('%4d %4d %10.2f %12d %10.2f\n', WL, FL, acc, area, acc_float-acc);

        % "Best" = highest accuracy; ties broken by smaller area.
        if (acc > best.acc) || (acc == best.acc && area < best.area)
            best.acc = acc; best.WL = WL; best.FL = FL; best.area = area;
        end
    end
end

%% ---- pick the knee ------------------------------------------------------
% Engineering choice: the smallest word length that stays within 1 percentage
% point of the floating-point baseline.  That is the number to justify in the
% report, not simply the highest-accuracy point.
T = cell2mat(rows);
tol = 1.0;
ok  = T(:,3) >= (acc_float - tol);

if any(ok)
    cand = T(ok, :);
    [~, i_small] = min(cand(:,4));       % smallest area among acceptable
    knee = cand(i_small, :);
    fprintf('\n--- Selected operating point ------------------------------\n');
    fprintf('  Smallest precision within %.1f pp of float:\n', tol);
    fprintf('  WL = %d, FL = %d  ->  accuracy %.2f %% (area proxy %d)\n', ...
            knee(1), knee(2), knee(3), knee(4));
else
    fprintf('\n  No precision met the %.1f pp tolerance.\n', tol);
    knee = [];
end

fprintf('  Highest accuracy overall: WL=%d FL=%d -> %.2f %%\n', ...
        best.WL, best.FL, best.acc);

%% ---- save table ---------------------------------------------------------
if ~exist('../results', 'dir'), mkdir('../results'); end

fid = fopen('../results/bit_sweep.csv', 'w');
fprintf(fid, 'WL,FL,accuracy_percent,area_proxy,accuracy_loss_pp\n');
for r = 1:size(T, 1)
    fprintf(fid, '%d,%d,%.4f,%d,%.4f\n', T(r,1), T(r,2), T(r,3), T(r,4), T(r,5));
end
fprintf(fid, '\n# floating-point baseline,%.4f\n', acc_float);
fclose(fid);
fprintf('\nWrote ../results/bit_sweep.csv\n');

%% ---- plot ---------------------------------------------------------------
% For each WL keep the best FL, then plot accuracy and area against WL.
best_per_WL = zeros(numel(WL_list), 3);
for n = 1:numel(WL_list)
    sel = T(T(:,1) == WL_list(n), :);
    [a, ia] = max(sel(:,3));
    best_per_WL(n, :) = [WL_list(n), a, sel(ia,4)];
end

f = figure('Position', [100 100 900 380]);

subplot(1,2,1);
plot(best_per_WL(:,1), best_per_WL(:,2), '-o', 'LineWidth', 1.6); hold on;
yline(acc_float, '--', 'float baseline', 'LineWidth', 1.2);
yline(85, ':', '85 % requirement', 'LineWidth', 1.2, 'Color', [0.8 0.2 0.2]);
grid on; xlabel('Word length WL (bits)'); ylabel('Test accuracy (%)');
title('Accuracy vs precision (best FL per WL)');

subplot(1,2,2);
yyaxis left;
plot(best_per_WL(:,1), best_per_WL(:,3), '-s', 'LineWidth', 1.6);
ylabel('Area proxy (bit-equivalents)');
yyaxis right;
plot(best_per_WL(:,1), best_per_WL(:,2), '-o', 'LineWidth', 1.6);
ylabel('Test accuracy (%)');
grid on; xlabel('Word length WL (bits)');
title('Accuracy / area trade-off');

saveas(f, '../results/bit_sweep.png');
fprintf('Wrote ../results/bit_sweep.png\n');
