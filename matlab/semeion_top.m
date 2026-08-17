%Top Script to Train and Classify Handwritten Digits
clear all;

disp('Starting ...');

load_randomized_data = 1;

if (load_randomized_data)
    % Load Data from .mat file
    % This data is randomized
    load('semeion_data_randomized.mat');
else
    % Load Data from .data file
    % This data is arranged in increasing order of digit. so randomize
    data = load('semeion.data');
    data = data(randperm(size(data, 1)), :); % Randomize data rows
end

hn1 = 20; % Number of neurons in the first hidden layer

% Divide the dataset into training and testing
traind = 1100; % Training set
testd = 493; % Testing set
train_data = data(1:traind, :);
test_data = data((traind + (1:testd)), :);

% Training function to get weights and biases and save them
% Comment out the 2 lines below when a desired test accuracy is reached and
% you want to run only inference.
[w12, w23, b12, b23] = training(train_data, traind, hn1);
save('trained_params.mat', 'w12', 'w23', 'b12', 'b23');

% Load the saved training parameters
load('trained_params.mat', 'w12', 'w23', 'b12', 'b23');

% Convert weights and biases to fixed-point format
w_12_fi = fi(w12, 1, 8, 5);  % Fixed-point for w12 (8 bits, 5 fractional)
w_23_fi = fi(w23, 1, 8, 5);  % Fixed-point for w23 (8 bits, 5 fractional)
b_12_fi = fi(b12, 1, 8, 5);  % Fixed-point for b12 (8 bits, 5 fractional)
b_23_fi = fi(b23, 1, 8, 5);  % Fixed-point for b23 (8 bits, 5 fractional)

% Check train data accuracy
train_accuracy = inference(train_data, traind, w_12_fi, w_23_fi, b_12_fi, b_23_fi);
fprintf('Train Accuracy: %f %% \n', train_accuracy);

% Check test data accuracy
test_accuracy = inference(test_data, testd, w_12_fi, w_23_fi, b_12_fi, b_23_fi);
fprintf('Test Accuracy: %f %% \n', test_accuracy);

disp('Done!');

% Display a sample image
img_num = 20;
sample_img_vector = data(img_num, 1:256);
sample_img = reshape(sample_img_vector, [16, 16]);
imshow(sample_img.');

% =======================
% Write Fixed-Point Weights and Biases to Text Files

% Convert the fixed-point values to binary strings
w12_bin = bin(w_12_fi);  % Convert fixed-point w12 to binary
w23_bin = bin(w_23_fi);  % Convert fixed-point w23 to binary
b12_bin = bin(b_12_fi);  % Convert fixed-point b12 to binary
b23_bin = bin(b_23_fi);  % Convert fixed-point b23 to binary

% Open the files for writing in binary format
fileID_w12 = fopen('weights_12.txt', 'w');
fileID_w23 = fopen('weights_23.txt', 'w');
fileID_b12 = fopen('biases_12.txt', 'w');
fileID_b23 = fopen('biases_23.txt', 'w');

% Specify delimiter (e.g., tab '\t' or comma ',')
delimiter = '\t';  % Change this to your desired delimiter (e.g., '\t' for tab, ',' for comma)

% Write the binary values to the text files with delimiter
% Write weights W_12 to file in binary format with delimiter
for i = 1:size(w12_bin, 1)  % Iterate over rows
    if i == size(w12_bin, 1)  % No delimiter after the last value
        fprintf(fileID_w12, '%s\n', w12_bin(i, :));  % Use row indexing
    else
        fprintf(fileID_w12, '%s%s', w12_bin(i, :), delimiter);  % Add delimiter
    end
end

% Write weights W_23 to file in binary format with delimiter
for i = 1:size(w23_bin, 1)  % Iterate over rows
    if i == size(w23_bin, 1)  % No delimiter after the last value
        fprintf(fileID_w23, '%s\n', w23_bin(i, :));  % Use row indexing
    else
        fprintf(fileID_w23, '%s%s', w23_bin(i, :), delimiter);  % Add delimiter
    end
end

% Write biases B_12 to file in binary format with delimiter
for i = 1:size(b12_bin, 1)  % Iterate over rows
    if i == size(b12_bin, 1)  % No delimiter after the last value
        fprintf(fileID_b12, '%s\n', b12_bin(i, :));  % Use row indexing
    else
        fprintf(fileID_b12, '%s%s', b12_bin(i, :), delimiter);  % Add delimiter
    end
end

% Write biases B_23 to file in binary format with delimiter
for i = 1:size(b23_bin, 1)  % Iterate over rows
    if i == size(b23_bin, 1)  % No delimiter after the last value
        fprintf(fileID_b23, '%s\n', b23_bin(i, :));  % Use row indexing
    else
        fprintf(fileID_b23, '%s%s', b23_bin(i, :), delimiter);  % Add delimiter
    end
end

% Close the files
fclose(fileID_w12);
fclose(fileID_w23);
fclose(fileID_b12);
fclose(fileID_b23);

disp('Fixed-point weights and biases saved to binary text files with delimiter!');
