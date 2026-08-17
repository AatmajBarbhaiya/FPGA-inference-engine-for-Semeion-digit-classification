%% SHOW_10_IMAGES  Display 10 test digits with their classified results
%
% Deliverable: "A test MATLAB script to show 10 images and their classified
%               results."
%
% Renders a 2x5 montage of held-out test images.  Each title shows the
% predicted class and, when the prediction is wrong, the true class as well;
% correct panels are titled in green and incorrect ones in red so the result
% is readable at a glance in the report and the demo video.
%
% Predictions come from inference_fixed, i.e. the bit-exact fixed-point model,
% so the labels shown here are the ones the silicon produces.
%
% Outputs
%   results/ten_images.png
%
% Run from the matlab/ directory.

clear; clc;

addpath(pwd);

WL = 8;      % keep in step with the precision chosen by bit_sweep.m
FL = 5;

%% ---- data and parameters -----------------------------------------------
S = load('semeion_data_randomized.mat');
fn = fieldnames(S);
data = S.(fn{1});

traind = 1100;
testd  = 493;
test_data = data(traind + (1:testd), :);

P = load('trained_params.mat', 'w12', 'w23', 'b12', 'b23');

%% ---- classify the whole test set, then show ten of them ----------------
[acc, preds, truth] = inference_fixed(test_data, testd, ...
                                      P.w12, P.w23, P.b12, P.b23, WL, FL);

fprintf('Fixed-point (s%d.%d) test accuracy: %.2f %%\n', WL, FL, acc);

% Show a spread rather than the first ten in a row.
sel = round(linspace(1, testd, 10));

f = figure('Position', [80 80 1000 440], 'Color', 'w');

for n = 1:10
    i = sel(n);
    img = reshape(test_data(i, 1:256), [16 16]).';

    subplot(2, 5, n);
    imshow(img, 'InitialMagnification', 'fit');

    if preds(i) == truth(i)
        title(sprintf('pred %d', preds(i)), ...
              'Color', [0 0.5 0], 'FontWeight', 'bold');
    else
        title(sprintf('pred %d (true %d)', preds(i), truth(i)), ...
              'Color', [0.8 0 0], 'FontWeight', 'bold');
    end
end

sgtitle(sprintf(['Semeion test images - fixed-point s%d.%d inference ' ...
                 '(set accuracy %.2f %%)'], WL, FL, acc));

if ~exist('../results', 'dir'), mkdir('../results'); end
saveas(f, '../results/ten_images.png');
fprintf('Wrote ../results/ten_images.png\n');

%% ---- also print the ten results as text for the report -----------------
fprintf('\n%6s %10s %10s %8s\n', 'index', 'predicted', 'true', 'result');
fprintf('%s\n', repmat('-', 1, 38));
for n = 1:10
    i = sel(n);
    if preds(i) == truth(i)
        verdict = 'OK';
    else
        verdict = 'MISS';
    end
    fprintf('%6d %10d %10d %8s\n', i, preds(i), truth(i), verdict);
end
