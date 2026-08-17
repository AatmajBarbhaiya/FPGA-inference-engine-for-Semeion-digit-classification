function q = quant_int(x, WL, FL)
%QUANT_INT  Quantise doubles to a signed Q(WL-FL-1).FL integer LSB count.
%
%   Returns the raw two's-complement integer that the hardware register would
%   hold, i.e. round(x * 2^FL) saturated to [-2^(WL-1), 2^(WL-1)-1].
%   Working in integer LSB counts (rather than MATLAB fi objects) is what makes
%   the software model bit-exact against the Verilog.
%
%   x   - array of real values
%   WL  - total word length in bits (including sign)
%   FL  - number of fractional bits

    q = round(x * 2^FL);
    q = min(max(q, -2^(WL-1)), 2^(WL-1) - 1);
end
