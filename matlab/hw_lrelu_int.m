function y = hw_lrelu_int(x)
%HW_LRELU_INT  Bit-exact model of the leaky ReLU implemented in inference.v.
%
%   The RTL avoids a multiplier by approximating the 0.02 negative slope as
%   two arithmetic right shifts:
%
%       y = x                            for x >= 0
%       y = (x >>> 6) + (x >>> 8)        for x <  0
%
%   2^-6 + 2^-8 = 0.01953125, which is 0.98 % below the reference 0.02.
%   Verilog >>> on a signed value floors toward -Inf, so floor() is the
%   matching MATLAB operation -- NOT fix() or round().
%
%   x - integer LSB counts (see quant_int)

    y = x;
    n = x < 0;
    y(n) = floor(x(n) / 64) + floor(x(n) / 256);
end
