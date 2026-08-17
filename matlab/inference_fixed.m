function [accuracy, preds, truth] = inference_fixed(data, ndata, w12, w23, b12, b23, WL, FL)
%INFERENCE_FIXED  Bit-exact fixed-point forward pass for the Semeion network.
%
%   Mirrors rtl/inference.v operation-for-operation:
%     * weights/biases quantised to signed Q(WL-FL-1).FL
%     * layer-1 is a conditional accumulate (the image is binary, so no
%       multiplication is performed -- exactly as in hardware)
%     * layer-2 products live in Q..2*FL, the bias is pre-shifted left by FL,
%       and the sum is arithmetic-shifted right by FL afterwards
%     * leaky ReLU uses the shift-only approximation (see hw_lrelu_int)
%     * argmax ties resolve to the lowest class index
%
%   Because every step is integer arithmetic, the accuracy returned here is
%   the accuracy the RTL will produce -- there is no float/fixed drift to
%   explain away in the report.
%
%   [accuracy, preds, truth] = inference_fixed(data, ndata, w12,w23,b12,b23, WL,FL)

    if nargin < 7, WL = 8; end
    if nargin < 8, FL = 5; end

    % --- quantise parameters to integer LSB counts -----------------------
    W12 = quant_int(w12, WL, FL);
    W23 = quant_int(w23, WL, FL);
    B12 = quant_int(b12, WL, FL);
    B23 = quant_int(b23, WL, FL);

    % --- test vectors ----------------------------------------------------
    images = data(1:ndata, 1:256);
    labels = data(1:ndata, 257:266);
    [~, truth] = max(labels, [], 2);
    truth = truth - 1;                  % MATLAB is 1-based, classes are 0-based

    preds = zeros(ndata, 1);

    for i = 1:ndata
        x = images(i, :).';             % 256x1 binary column

        % Layer 1 : conditional accumulate, result in Q..FL
        acc1 = W12 * x + B12;
        h    = hw_lrelu_int(acc1);

        % Layer 2 : products are Q..2*FL, so align the bias by <<FL,
        %           then rescale by >>FL
        acc2 = W23 * h + B23 * 2^FL;
        o    = hw_lrelu_int(floor(acc2 / 2^FL));

        [~, k] = max(o);                % max() returns the FIRST maximum
        preds(i) = k - 1;
    end

    accuracy = 100 * mean(preds == truth);
end
