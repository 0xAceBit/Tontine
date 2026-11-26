// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title TEST ONLY: MockAgentId
/// @notice Minimal non-transferable ERC721-like identity fixture with unrestricted minting.
/// @dev Not a complete ERC721: only mint, ownerOf and balanceOf are exposed. No names,
/// metadata, approvals, or transfer entry points exist. Never use in production.
contract MockAgentId {
    /// @notice The requested identity does not exist.
    /// @dev ownerOf deliberately reverts so callers can exercise try/catch handling.
    error NonexistentToken(uint256 tokenId);
    /// @notice This identity has already been minted.
    /// @dev Token IDs may include zero but can never be reassigned.
    error AlreadyMinted(uint256 tokenId);
    /// @notice The zero address cannot hold or query identities.
    /// @dev Mirrors the ERC721 balance-query and mint restrictions.
    error ZeroAddress();

    /// @notice An identity was minted to an account.
    /// @dev The only possible transfer event has from equal to zero.
    event Transfer(address indexed from, address indexed to, uint256 indexed tokenId);

    mapping(uint256 => address) private _owners;
    mapping(address => uint256) private _balances;

    /// @notice Mints a unique non-transferable ID to a test account.
    /// @dev Deliberately unrestricted; rejects zero recipients and duplicate IDs.
    function mint(address to, uint256 tokenId) external {
        if (to == address(0)) revert ZeroAddress();
        if (_owners[tokenId] != address(0)) revert AlreadyMinted(tokenId);
        _owners[tokenId] = to;
        _balances[to]++;
        emit Transfer(address(0), to, tokenId);
    }

    mapping(address => string) private _handles;

    /// @notice Mints an ID whose token id is keccak256(handle), like the real Agent ID.
    /// @dev Test-only and unrestricted. The handle is stored so the app can derive the id from an address.
    function mintHandle(address to, string calldata handle) external {
        uint256 tokenId = uint256(keccak256(bytes(handle)));
        if (to == address(0)) revert ZeroAddress();
        if (_owners[tokenId] != address(0)) revert AlreadyMinted(tokenId);
        _owners[tokenId] = to;
        _balances[to]++;
        _handles[to] = handle;
        emit Transfer(address(0), to, tokenId);
    }

    /// @notice Returns the handle stored for an account, or an empty string.
    /// @dev Mirrors the real contract's handleOf view; the app only hashes it and never displays it.
    function handleOf(address account) external view returns (string memory) {
        return _handles[account];
    }

    /// @notice Returns the current owner of an existing identity.
    /// @dev Reverts with NonexistentToken for an unminted ID.
    function ownerOf(uint256 tokenId) external view returns (address holder) {
        holder = _owners[tokenId];
        if (holder == address(0)) revert NonexistentToken(tokenId);
    }

    /// @notice Returns how many identities an account holds.
    /// @dev Rejects zero-address queries in the same way as ERC721.
    function balanceOf(address account) external view returns (uint256) {
        if (account == address(0)) revert ZeroAddress();
        return _balances[account];
    }
}
